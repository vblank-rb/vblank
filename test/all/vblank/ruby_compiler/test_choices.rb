# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A screen of a game, which holds the game and so is in no room, with a count of its own.
class ChoiceMenu
  def initialize(game)
    @game = game
    @steps = 0
    @picked = 2
  end

  attr_reader :steps
  attr_accessor :picked

  def step(amount) = @steps += amount
  def worth = 10
  def over? = @steps > 2
  def maybe = @steps > 1 ? @steps : nil
  def menu_only = @picked += 5
end

# Another, whose methods answer otherwise.
class ChoicePlay
  def initialize(game)
    @game = game
    @steps = 100
    @picked = 7
    @extra = 0
  end

  attr_reader :steps, :extra
  attr_accessor :picked

  def step(amount)
    @steps += amount * 3
    @extra += 1
  end

  def worth = @extra * 2
  def over? = @steps > 110
  def maybe = nil
end

# A third, which a method of its own changes the game's place by.
class ChoiceOver
  def initialize(game)
    @game = game
    @steps = 1000
    @picked = 0
  end

  attr_reader :steps
  attr_accessor :picked

  def step(amount) = @steps -= amount
  def worth = 1
  def over? = false
  def maybe = 4
end

# A pair of parts no room holds, of one class.
class ChoiceSide
  def initialize(game, x)
    @game = game
    @x = x
  end

  attr_accessor :x

  def move(by) = @x += by
  def ==(other) = other.is_a?(ChoiceSide) && other.x == @x
end

# A base class, and two that inherit or change its methods.
class ChoiceBase
  def initialize(game, n)
    @game = game
    @n = n
  end

  attr_reader :n

  def go(by) = @n += step_of(by)
  def step_of(by) = by
end

class ChoiceDouble < ChoiceBase
  def step_of(by) = by * 2
end

module ChoiceShout
  def go(by) = @n += by + 100
end

class ChoiceLoud < ChoiceBase
  prepend ChoiceShout
  alias again go
end

# A part that holds the one being played, and changes it.
class ChoiceOwner
  def initialize(first, second)
    @first = first
    @second = second
    @now = first
    @none = nil
  end

  attr_accessor :now, :none

  def flip = @now = @now.equal?(@first) ? @second : @first
  def step(by) = @now.step(by)
  def pick(one) = one || @second
end

# Structs, compared by their members, and a class whose `===` is its own.
ChoiceNear = Struct.new(:game, :x)
ChoiceFar = Struct.new(:game, :x)

class ChoicePicky
  def initialize(game) = @game = game
  def ===(other) = other.is_a?(ChoiceMenu)
end

# Parts in an order of their own.
class ChoiceLow
  include Comparable

  def initialize(game, n)
    @game = game
    @n = n
  end

  attr_accessor :n

  def <=>(other) = @n <=> other.n
  def +(other) = other * 2
  def after(k) = self + k
end

class ChoiceHigh < ChoiceLow
  def <=>(other) = other.n <=> 4
end

class ChoiceCount
  def initialize(n) = @n = n
  def up(by) = @n += by
end

class ChoiceTally
  def initialize(n) = @n = n
  def up(by) = @n += by * 2
end

class ChoiceUnequal
  def initialize(n) = @n = n
  attr_accessor :n

  def equal?(_other) = false
end

class ChoiceLessEqual < ChoiceUnequal
  def more = 1
end

class ChoiceAgrees
  def initialize(n) = @n = n
  attr_accessor :n

  def ==(_other) = true
  def eql?(_other) = true
  def ===(_other) = true
end

class ChoiceThree
  def initialize(game)
    @game = game
    @n = 0
  end

  attr_accessor :n

  def ==(other) = other == @n
end

class ChoiceAlike
  BOTH = [1, 2].freeze

  def initialize(game, n)
    @game = game
    @n = n
  end

  attr_reader :n

  def both = BOTH
end

class ChoiceDeep
  def initialize(game)
    @game = game
    @after = nil
  end

  attr_accessor :after

  def deep?(x) = x > 0 && deep?(x - 1)
  def holds?(one) = @after == one || (@after && @after.holds?(one))
end

class ChoiceOdd
  def initialize(game) = @game = game
  def ! = true
end

# The state pattern: an object each, held by constants.
class ChoiceIdle
  def next_state(k) = k > 3 ? CHOICE_WALK : self
  def number = 1
end

class ChoiceWalk
  def next_state(k) = k > 6 ? CHOICE_IDLE : self
  def number = 2
end

CHOICE_IDLE = ChoiceIdle.new
CHOICE_WALK = ChoiceWalk.new

# A line of text the game reads from one of its tables, named by slot.
ChoiceLine = Data.define(:slot, :letters)
CHOICE_LINES = [ChoiceLine.new(slot: :a, letters: 2), ChoiceLine.new(slot: :b, letters: 3)].freeze

# A screen of text whose tables setup keeps in a Hash, by slot, and that reads one of them a pass.
class ChoiceTextScreen
  def initialize(game)
    @tables = CHOICE_LINES.to_h { |line| [line.slot, game.table(line.slot, Array.new(line.letters) { |at| (at * 4) + line.letters })] }
    @shown = 0
    @k = 0
  end

  attr_reader :shown

  def step
    @k += 1
    if @k.odd?
      string = @tables.fetch(:a)
      @shown = (@shown * 3) + string[1]
    end
    return unless @k > 2

    string = @tables.fetch(:b)
    @shown = (@shown * 3) + string[@k % string.length]
  end
end

# A place that holds one of several parts setup made, of one class or more, and nil among them.
class TestChoices < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, *Object.constants.grep(/\AChoice|\ACHOICE/).map(&:to_s)]

  def test_a_place_given_parts_of_two_classes
    agrees("@scene = @menu, then @play", reads: %i[log m p], passes: 9, on: COMPILER) do
      @menu = ChoiceMenu.new(self)
      @play = ChoicePlay.new(self)
      @scene = @menu
      k = log = m = p = 0
      game_loop do
        k += 1
        @scene = @play if k == 3
        @scene = @menu if k == 7
        @scene.step(k)
        log = (log * 3) + @scene.worth + @scene.steps
        log %= 100_000
        m = @menu.steps
        p = @play.steps
      end
    end
  end

  def test_a_local_of_setup_and_one_of_the_pass
    agrees("scene = k.even? ? menu : play", reads: %i[log m], passes: 8, on: COMPILER) do
      menu = ChoiceMenu.new(self)
      play = ChoicePlay.new(self)
      over = ChoiceOver.new(self)
      scene = menu
      k = log = m = 0
      game_loop do
        k += 1
        now = k.even? ? menu : play
        now.step(1)
        now = over if k > 5
        scene = now
        scene.step(2)
        log = ((log * 2) + now.steps + scene.worth) % 10_000
        m = menu.steps
      end
    end
  end

  def test_nil_among_them
    agrees("@target = k > 3 ? @left : nil", reads: %i[log n], passes: 12, on: COMPILER) do
      @menu = ChoiceMenu.new(self)
      @play = ChoicePlay.new(self)
      @target = nil
      k = log = n = 0
      game_loop do
        k += 1
        @target = k > 3 ? @menu : nil
        @target = @play if k > 6
        @target = nil if k == 9
        n += 1 if @target.nil?
        n += 10 if @target
        @target&.step(2)
        log += @target ? @target.steps : 1
        log += @target&.worth || 5
        @target ||= @play
        log += @target.worth
      end
    end
  end

  def test_a_place_never_given_anything_else_before_it_is_read
    stops("@target.step with nil", /undefined method 'step' for nil/, passes: 3, on: COMPILER) do
      @menu = ChoiceMenu.new(self)
      @play = ChoicePlay.new(self)
      @target = nil
      k = 0
      game_loop do
        k += 1
        @target.step(1) if k == 2
        @target = @menu if k == 4
        @target = @play if k == 5
      end
    end
  end

  def test_parts_of_one_class_that_no_room_holds
    agrees("@near = @left or @right", reads: %i[log l r], passes: 8, on: COMPILER) do
      @left = ChoiceSide.new(self, 1)
      @right = ChoiceSide.new(self, 20)
      @near = @left
      k = log = l = r = 0
      game_loop do
        k += 1
        @near = k % 3 == 0 ? @left : @right
        @near.move(k)
        @near.x += 1
        @near.x -= 2 if @near == @left
        log = (log + (@near.equal?(@left) ? 100 : 1) + @near.x) % 10_000
        l = @left.x
        r = @right.x
      end
    end
  end

  def test_fields_read_and_written
    agrees("@scene.picked = k; += ; ||=", reads: %i[log m p], passes: 8, on: COMPILER) do
      @menu = ChoiceMenu.new(self)
      @play = ChoicePlay.new(self)
      @menu.picked = nil
      @scene = @menu
      k = log = m = p = 0
      game_loop do
        k += 1
        @scene = k.odd? ? @menu : @play
        @scene.picked ||= k
        @scene.picked += 2
        x = (@scene.picked = k + 3)
        @scene.picked = nil if k == 4
        log = ((log * 2) + x + (@scene.picked || 50)) % 10_000
        m = @menu.picked || 0
        p = @play.picked || 0
      end
    end
  end

  def test_the_questions_every_object_answers
    agrees("==, equal?, is_a?, case, nil?", reads: %i[log], passes: 8, on: COMPILER) do
      @menu = ChoiceMenu.new(self)
      @play = ChoicePlay.new(self)
      @over = ChoiceOver.new(self)
      @scene = nil
      k = log = 0
      game_loop do
        k += 1
        @scene = k.odd? ? @menu : @play
        @scene = @over if k % 5 == 0
        @scene = nil if k == 6
        log *= 2
        log += 1 if @scene == @menu
        log += 2 if @play == @scene
        log += 4 if @scene.equal?(@over)
        log += 8 if @scene != @menu
        log += 16 if @scene.is_a?(ChoicePlay)
        log += 32 if @scene.is_a?(ChoiceBase)
        log += 64 unless @scene.nil?
        log += 128 if @scene == 3
        log += 256 if 3 == @scene
        log += 512 if @scene.instance_of?(ChoiceOver)
        log += 1024 if @scene.eql?(nil)
        log += 2048 if nil == @scene
        log += 4096 if !@scene
        log += 8192 if @scene != nil
        log %= 1_000_003
        case @scene
        when ChoiceMenu then log += 3
        when ChoicePlay, ChoiceOver then log += 7
        when nil then log += 11
        end
        case @scene
        when @menu then log += 13
        when @over then log += 17
        else log += 19
        end
        case @menu
        when @scene then log += 23
        end
      end
    end
  end

  def test_a_class_test_says_which_class_it_is
    agrees("if @scene.is_a?(ChoiceMenu) then @scene.menu_only", reads: %i[log], passes: 8, on: COMPILER) do
      @menu = ChoiceMenu.new(self)
      @play = ChoicePlay.new(self)
      @over = ChoiceOver.new(self)
      @scene = nil
      k = log = 0
      game_loop do
        k += 1
        @scene = @menu if k % 3 == 0
        @scene = @play if k % 3 == 1
        @scene = @over if k == 5
        @scene = nil if k == 8
        x = 0
        x = @scene.menu_only if @scene.is_a?(ChoiceMenu)
        case @scene
        when ChoiceMenu then x += @scene.menu_only
        when ChoicePlay then x += @scene.extra
        end
        if @scene.is_a?(ChoiceMenu) || @scene.nil?
          x += 1
        else
          x += @scene.worth
        end
        @scene = @play if @scene.is_a?(ChoiceMenu)
        x += @scene.extra if @scene.is_a?(ChoicePlay)
        log = ((log * 2) + x) % 100_000
      end
    end
  end

  def test_what_a_class_test_says_ends_with_a_write
    agrees("if @scene.is_a?(ChoiceMenu) ... @scene = @play ... @scene.worth", reads: %i[log], passes: 8, on: COMPILER) do
      @menu = ChoiceMenu.new(self)
      @play = ChoicePlay.new(self)
      @scene = @menu
      k = log = 0
      flip = func(:flip) { @scene = k.odd? ? @play : @menu }
      game_loop do
        k += 1
        if @scene.is_a?(ChoiceMenu)
          log += @scene.worth
          @scene = @play if k > 2
          log += @scene.worth * 3
          call :flip
          log += @scene.steps
        end
        if @scene.equal?(@menu)
          2.times do
            log += @scene.worth
            @scene = @play
          end
        end
        i = 0
        while i < 3
          log += @scene.worth
          @scene = @scene.is_a?(ChoicePlay) ? @menu : @play
          @scene.step(1)
          i += 1
        end
        log %= 100_000
      end
    end
  end

  def test_a_method_only_one_of_them_has
    stops("@scene.menu_only on ChoicePlay", /undefined method 'menu_only' for an instance of ChoicePlay \(NoMethodError\)/, passes: 4, on: COMPILER) do
      @menu = ChoiceMenu.new(self)
      @play = ChoicePlay.new(self)
      @scene = @menu
      k = 0
      game_loop do
        k += 1
        @scene = @play if k == 3
        @scene.menu_only
      end
    end
  end

  def test_the_receiver_then_the_arguments_then_the_method
    agrees("@scene.step(@scene = ...)", reads: %i[log m p a], passes: 6, on: COMPILER) do
      @menu = ChoiceMenu.new(self)
      @play = ChoicePlay.new(self)
      @scene = @menu
      k = log = m = p = a = 0
      game_loop do
        k += 1
        @scene.step((@scene = k.odd? ? @play : @menu) ? (a += 1) : 0)
        now = @scene
        now.step(now.step(a) && (a += 2))
        log = ((log * 2) + @scene.steps) % 10_000
        @scene.picked += (@scene = @menu).picked
        m = (@menu.steps * 100) + @menu.picked
        p = (@play.steps * 100) + @play.picked
        @menu.picked %= 50
        @play.picked %= 50
      end
    end
  end

  def test_answers_of_several_kinds
    agrees("x = @scene.maybe; if @scene.over?", reads: %i[log], passes: 9, on: COMPILER) do
      @menu = ChoiceMenu.new(self)
      @play = ChoicePlay.new(self)
      @over = ChoiceOver.new(self)
      @scene = @menu
      k = log = 0
      game_loop do
        k += 1
        @scene = @play if k == 3
        @scene = @over if k == 5
        @scene = @menu if k == 6
        @scene.step(1)
        x = @scene.maybe
        log = (log * 2) + (x.nil? ? 7 : x)
        log += 3 if @scene.over?
        log += 5 unless @scene.over? || k.odd?
        log += @scene.maybe || 1
        log %= 100_000
      end
    end
  end

  def test_inherited_prepended_and_aliased_methods
    agrees("a base class, a subclass and one that prepends", reads: %i[log a b c], passes: 8, on: COMPILER) do
      @base = ChoiceBase.new(self, 1)
      @double = ChoiceDouble.new(self, 2)
      @loud = ChoiceLoud.new(self, 3)
      @now = @base
      k = log = a = b = c = 0
      game_loop do
        k += 1
        @now = @double if k % 3 == 1
        @now = @loud if k % 3 == 2
        @now = @base if k == 6
        log += @now.go(k)
        log += @now.again(1) if @now.is_a?(ChoiceLoud)
        log += 1 if @now.is_a?(ChoiceBase)
        log += 2 if @now.instance_of?(ChoiceBase)
        log %= 10_000
        a = @base.n
        b = @double.n
        c = @loud.n
      end
    end
  end

  def test_a_part_that_holds_the_choice_handed_parameters_and_answers
    agrees("owner.flip, owner.now, owner.pick(choice)", reads: %i[log m p], passes: 8, on: COMPILER) do
      menu = ChoiceMenu.new(self)
      play = ChoicePlay.new(self)
      owner = ChoiceOwner.new(menu, play)
      k = log = m = p = 0
      game_loop do
        k += 1
        owner.step(k)
        owner.flip if k % 3 == 0
        owner.now.step(1)
        owner.none = owner.now if k == 4
        owner.none = nil if k == 7
        picked = owner.pick(owner.none)
        log = ((log * 2) + picked.worth + owner.flip.steps) % 10_000
        m = menu.steps
        p = play.steps
      end
    end
  end

  def test_structs_compared_by_their_members
    agrees("@one == @other, Structs of two classes", reads: %i[log], passes: 8, on: COMPILER) do
      @near = ChoiceNear.new(self, 1)
      @near2 = ChoiceNear.new(self, 4)
      @far = ChoiceFar.new(self, 1)
      @one = @near
      @two = @far
      k = log = 0
      game_loop do
        k += 1
        @one = k.odd? ? @near : @far
        @two = k % 3 == 0 ? @near2 : @near
        @near.x += 1 if k == 3 || k == 5
        @near2.x -= 1 if k == 6
        log *= 2
        log += 1 if @one == @two
        log += 2 if @one == @near2
        log += 4 if @near2 == @two
        log += 8 if @one.equal?(@two)
        log += 16 if @one != @near
        log += 32 if @one.eql?(@two)
        log += 64 if @near === @one
        log %= 10_000
        case @one
        when @two then log += 3
        when @near then log += 5
        end
      end
    end
  end

  def test_a_class_with_its_own_case_test
    agrees("when @picky, a part with its own ===", reads: %i[log], passes: 6, on: COMPILER) do
      @menu = ChoiceMenu.new(self)
      @play = ChoicePlay.new(self)
      @picky = ChoicePicky.new(self)
      @scene = @menu
      @tester = @picky
      k = log = 0
      game_loop do
        k += 1
        @scene = k.odd? ? @play : @menu
        @tester = k > 3 ? @picky : @menu
        log *= 2
        case @scene
        when @picky then log += 1
        end
        case @scene
        when @tester then log += 4
        else log += 8
        end
      end
    end
  end

  def test_objects_constants_hold
    agrees("the state pattern over constants", reads: %i[log], passes: 12, on: COMPILER) do
      @state = CHOICE_IDLE
      k = log = 0
      game_loop do
        k += 1
        @state = @state.next_state(k % 9)
        log = ((log * 3) + @state.number) % 100_000
        log += 1 if @state == CHOICE_WALK
      end
    end
  end

  def test_a_chain_kept_for_its_value
    agrees("@one || @two of two classes", reads: %i[log], passes: 8, on: COMPILER) do
      @menu = ChoiceMenu.new(self)
      @play = ChoicePlay.new(self)
      @one = nil
      @two = nil
      k = log = 0
      game_loop do
        k += 1
        @one = k % 3 == 0 ? @menu : nil
        @two = @play if k == 2
        now = @one || @two
        log += now ? now.worth : 3
        both = @one && @two
        log += both ? both.steps : 1
        log += (@one || @play).steps
        @two &&= @menu if k == 5
        log %= 10_000
      end
    end
  end

  def test_copied_round_several_places_and_swapped
    agrees("@a, @b = @b, @a", reads: %i[log], passes: 8, on: COMPILER) do
      @menu = ChoiceMenu.new(self)
      @play = ChoicePlay.new(self)
      @over = ChoiceOver.new(self)
      @a = @menu
      @b = @play
      @c = nil
      @d = nil
      k = log = 0
      game_loop do
        k += 1
        @a, @b = @b, @a
        @d = @c
        @c = @a if k > 2
        @b = @over if k == 5
        log = ((log * 2) + @a.worth + @b.steps + (@c ? @c.steps : 0) + (@d&.worth || 9)) % 10_000
        @a.step(1)
      end
    end
  end

  def test_comparable_and_a_parts_own_order
    agrees("@one < @two, @one <=> k", reads: %i[log], passes: 10, on: COMPILER) do
      @low = ChoiceLow.new(self, 1)
      @high = ChoiceHigh.new(self, 6)
      @one = @low
      @two = @high
      k = log = 0
      game_loop do
        k += 1
        @one = k % 3 == 0 ? @high : @low
        @two = k.even? ? @high : @low
        @low.n += 1
        log *= 2
        log += 1 if @one < @two
        log += 2 if @one == @two
        log += 4 if @low >= @two
        log += 8 if @two.between?(@low, @one)
        log += (@one <=> @two) + (@high <=> @one) + @low.after(k)
        log %= 100_003
      end
    end
  end

  def test_a_number_held_against_a_part_asks_its_own_equality
    agrees("when 3 on a part whose == is its own", reads: %i[log], passes: 6, on: COMPILER) do
      @right = ChoiceThree.new(self)
      @menu = ChoiceMenu.new(self)
      @one = @menu
      k = log = 0
      game_loop do
        k += 1
        @one = @right if k == 3
        @right.n += 1
        case @one
        when k then log += 1
        when 4 then log += 10
        else log += 100
        end
        case @right
        when 5 then log += 1000
        end
      end
    end
  end

  def test_what_every_one_of_them_gives_alike
    agrees("@scene.game.equal? and its block's numbers", reads: %i[log], passes: 4, on: COMPILER) do
      @menu = ChoiceAlike.new(self, 3)
      @play = ChoiceAlike.new(self, 5)
      @scene = @menu
      k = log = 0
      game_loop do
        k += 1
        @scene = @play if k == 2
        log += @scene.both[1] + @scene.n
      end
    end
  end

  def test_an_object_with_its_own_not_beside_nil_is_refused
    refused("!@scene, where one has its own !", /its own `!`/, on: :compiled) do
      @menu = ChoiceMenu.new(self)
      @odd = ChoiceOdd.new(self)
      @scene = nil
      k = m = 0
      game_loop do
        k += 1
        @scene = k.odd? ? @menu : @odd
        @scene = nil if k == 5
        m += 1 if !@scene
      end
    end
  end

  def test_a_change_to_a_frozen_part_stops_the_game
    stops("@n += 1 on a frozen part", /can't modify frozen ChoiceMenu: .* \(FrozenError\)/, passes: 2, on: COMPILER) do
      @menu = ChoiceMenu.new(self).freeze
      k = 0
      game_loop do
        k += 1
        @menu.step(1) if k == 2
      end
    end
  end

  def test_a_make_once_of_a_part_setup_made
    agrees("@one ||= @menu, read on another path", reads: %i[log], passes: 8, on: COMPILER) do
      @menu = ChoiceMenu.new(self)
      @play = ChoicePlay.new(self)
      @one = nil
      k = log = 0
      game_loop do
        k += 1
        log += @one ? @one.steps : 7
        @one ||= @menu if k == 3
        @one ||= @play if k == 2
        @menu.step(1)
      end
    end
  end

  # One that gives a part setup made is the one part, in the builds it takes to know the two fields played.
  def test_a_make_once_of_a_part_setup_made_takes_few_builds
    built = RubyAnswers::Builds.new
    game = proc do
      built << :built
      owner = ChoiceOwner.new(ChoiceLow.new(nil, 1), 2)
      k = m = 0
      game_loop do
        k += 1
        @one ||= owner.now
        @one.n += 1
        m += owner.now.n
      end
    end
    agrees("@one ||= owner.now", reads: %i[m], passes: 6, on: COMPILER, &game)
    built = RubyAnswers::Builds.new
    built_program(:compiled, &game)
    assert_equal 2, built.count
  end

  def test_one_read_above_its_make_once_of_a_part_no_room_holds
    agrees("@one read, then @one ||= owner.now", reads: %i[log], passes: 8, on: COMPILER) do
      owner = ChoiceOwner.new(ChoiceMenu.new(self), ChoicePlay.new(self))
      k = log = 0
      game_loop do
        k += 1
        log += @one ? @one.steps : 7
        @one ||= owner.now if k > 2
        @one&.step(1)
        log += owner.now.steps
      end
    end
  end

  def test_places_given_one_of_two_parts_each_take_few_builds
    built = RubyAnswers::Builds.new
    parts = proc do
      built << :built
      low = ChoiceCount.new(1)
      other = ChoiceTally.new(6)
      @a = low
      @b = low
      @c = other
      @d = low
      @e = other
      k = m = 0
      game_loop do
        k += 1
        @a = k.odd? ? low : other
        m += @a.up(1)
        @b = k > 3 ? low : other
        m += @b.up(1)
        @c = k < 3 ? low : other
        m += @c.up(1)
        @d = k.even? ? low : other
        m += @d.up(1)
        @e = k > 5 ? low : other
        m += @e.up(1)
      end
    end
    agrees("five places of one of two parts", reads: %i[m], passes: 8, on: COMPILER, &parts)
    built = RubyAnswers::Builds.new
    built_program(:compiled, &parts)
    assert_equal 2, built.count
  end

  # Ruby's own == asks which object it is and never the game's equal?, and so must all the compiler asks for itself.
  def test_a_class_with_its_own_equal_question_is_refused
    words = /A ChoiceUnequal, which has its own `equal\?`.*give the method another name/m
    refused("a == a", words, on: :compiled) { a = ChoiceUnequal.new(1); m = 0; game_loop { m += 2 if a == a; a.n += 1 } }
    refused("one of two", words, on: :compiled) do
      a = ChoiceUnequal.new(1)
      menu = ChoiceMenu.new(self)
      one = menu
      k = m = 0
      game_loop do
        k += 1
        one = k.odd? ? a : menu
        m += 1 if one == menu
      end
    end
    refused("made as the game plays", words, on: :compiled) { m = 0; game_loop { m += ChoiceUnequal.new(2).n } }
    refused("a place's start", words, on: :compiled) { @a = ChoiceUnequal.new(1); m = 0; game_loop { @a = nil; m += 1 unless @a } }
    refused("a class that inherits it", /A ChoiceLessEqual, which has its own `equal\?`/, on: :compiled) { a = ChoiceLessEqual.new(1); m = 0; game_loop { m += a.n } }
  end

  # A class whose `equal?` is Ruby's own, whatever else it answers its own way.
  def test_a_class_with_every_other_comparison_of_its_own
    agrees("own ==, eql? and ===", reads: %i[log], passes: 6, on: COMPILER) do
      @odd = ChoiceAgrees.new(1)
      @menu = ChoiceMenu.new(self)
      @one = @odd
      k = log = 0
      game_loop do
        k += 1
        @odd.n += 1
        @one = k.even? ? @odd : @menu
        log = (log * 2) + (@one.equal?(@odd) ? 1 : 2) + (@one == @menu ? 4 : 8) + (@one.eql?(@menu) ? 16 : 32)
        log += @one.is_a?(ChoiceAgrees) ? @one.n : @one.steps
        log %= 10_007
      end
    end
  end

  def test_a_part_handed_to_a_save_is_refused
    refused("save_data(:file) { keep one }", /save_data :file was asked to keep/, on: :compiled) do
      menu = ChoiceMenu.new(nil)
      play = ChoicePlay.new(nil)
      one = menu
      save_data(:file) { keep one }
      k = 0
      game_loop do
        k += 1
        one = k.odd? ? play : menu
        one.step(1)
      end
    end
  end

  # The answers of a call and of a test of it, on one line, are each kept in a place of their own.
  def test_a_when_of_what_a_call_gives
    agrees("when @menu, owner.now.me", reads: %i[log], passes: 9, on: COMPILER) do
      @menu = ChoiceMenu.new(self)
      @play = ChoicePlay.new(self)
      @over = ChoiceOver.new(self)
      @left = ChoiceSide.new(self, 1)
      @right = ChoiceSide.new(self, 1)
      owner = ChoiceOwner.new(@left, @over)
      @one = nil
      k = log = 0
      game_loop do
        k += 1
        owner.now = k % 3 == 0 ? @over : (k.even? ? @left : @right)
        @one = k % 4 == 0 ? @right : @play
        @one = nil if k == 7
        @right.x = k
        case @one
        when @menu, owner.pick(owner.now) then log += 1
        else log += 10
        end
      end
    end
  end

  def test_a_method_that_calls_itself_answers_as_ruby_does
    agrees("@n > 0 && deep?(x - 1)", reads: %i[k m], passes: 5, on: COMPILER) do
      @self_calling = ChoiceDeep.new(self)
      @other = ChoiceMenu.new(self)
      @one = @self_calling
      k = m = 0
      game_loop do
        k += 1
        @one = k.even? ? @self_calling : @other
        m += 1 if @self_calling.deep?(k)
      end
    end
    agrees("@after.equal?(one) || @after.holds?(one)", reads: %i[k m], passes: 6, on: COMPILER) do
      @first = ChoiceDeep.new(self)
      @second = ChoiceDeep.new(self)
      @first.after = @second
      k = m = 0
      game_loop do
        k += 1
        @first.after = nil if k == 4
        @second.after = @first if k == 5
        m += 1 if @first.holds?(@second)
      end
    end
  end

  def test_an_object_of_a_class_with_no_name_beside_another_is_refused
    refused("v = a Struct with no name, then a ChoiceNear", /holds an object of a class with no name/, on: :compiled) do
      pair = Struct.new(:x, :n)
      @v = pair.new(1, 2)
      k = m = 0
      game_loop do
        k += 1
        m += @v.x
        @v = pair.new(k, 1)
        @v = ChoiceNear.new(1, 2) if k > 4
      end
    end
  end

  def test_a_number_given_to_one_is_refused
    refused("@scene = @menu, then 3", /another kind|holds a ChoiceMenu/, on: :compiled) do
      @menu = ChoiceMenu.new(self)
      @play = ChoicePlay.new(self)
      @scene = @menu
      k = 0
      game_loop do
        k += 1
        @scene = @play if k == 2
        @scene = 3 if k == 4
      end
    end
  end

  def test_one_of_several_handed_to_a_verb_is_refused
    refused("draw_number @scene", /One of several objects/, on: :compiled) do
      @menu = ChoiceMenu.new(self)
      @play = ChoicePlay.new(self)
      @scene = @menu
      k = 0
      game_loop do
        k += 1
        @scene = @play if k == 2
        draw_number @scene, 0, 0, color: :white
      end
    end
  end

  # A table is a part setup made, so a place may hold one of several.
  def test_one_of_two_tables_given_under_tests_the_game_plays
    agrees("string = tables.fetch(:a) under a played test", reads: %i[m], passes: 4, on: COMPILER) do
      tables = { a: table(:ta, [1, 2]), b: table(:tb, [3, 4, 5]) }
      m = k = 0
      game_loop do
        k += 1
        if k.odd?
          string = tables.fetch(:a)
          m = (m * 3) + string[1]
        end
        if k > 2
          string = tables.fetch(:b)
          m = (m * 3) + string[2] + string.length
        end
      end
    end
  end

  def test_one_of_two_tables_a_part_keeps_in_a_hash
    agrees("string = @tables.fetch(:b) in a part's method", reads: %i[m], passes: 5, on: COMPILER) do
      screen = ChoiceTextScreen.new(self)
      m = 0
      game_loop do
        screen.step
        m = screen.shown
      end
    end
  end

  def test_one_of_two_tables_then_an_array_is_refused
    refused("string = [9, 9] after a table", /holds a table, then is given an Array/, on: :compiled) do
      tables = { a: table(:ta, [1, 2]), b: table(:tb, [3, 4, 5]) }
      m = k = 0
      game_loop do
        k += 1
        string = k.odd? ? tables.fetch(:a) : tables.fetch(:b)
        string = [9, 9] if k > 2
        m += string[1]
      end
    end
  end

  def test_one_of_two_tables_read_at_a_played_index_round_by_round
    agrees("string = tables.fetch(line.slot) in CHOICE_LINES.each", reads: %i[m], passes: 3, on: COMPILER) do
      tables = { a: table(:ta, [1, 2]), b: table(:tb, [3, 4, 5]) }
      m = 0
      game_loop do
        CHOICE_LINES.each do |line|
          string = tables.fetch(line.slot)
          i = 0
          while i < line.letters
            m = ((m * 3) + string[i]) % 10_007
            i += 1
          end
        end
      end
    end
  end

  def test_one_of_two_tables_or_nil_kept_past_the_pass
    agrees("@string nil, then one of two tables", reads: %i[m], passes: 5, on: COMPILER) do
      tables = { a: table(:ta, [1, 2]), b: table(:tb, [3, 4, 5]) }
      @string = nil
      m = k = 0
      game_loop do
        k += 1
        m = (m * 3) + (@string.nil? ? 7 : @string[1])
        @string = k.odd? ? tables.fetch(:a) : tables.fetch(:b) if k > 1
      end
    end
  end
end
