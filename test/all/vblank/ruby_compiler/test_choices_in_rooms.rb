# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# An enemy the game makes as it plays.
class ChosenBat
  def initialize(hp) = @hp = hp
  attr_accessor :hp

  def hurt(by) = @hp -= by
  def worth = 2
  def grow = ChosenBat.new(@hp + 1)
  def become(k) = ChosenWall.new(k, 5)
  def bat_only = 40
end

# Another, whose methods answer otherwise.
class ChosenWall
  def initialize(hp, thick)
    @hp = hp
    @thick = thick
  end

  attr_accessor :hp, :thick

  def hurt(by)
    @thick -= by
    @hp -= 1 if @thick < 0
  end

  def worth = @thick
  def grow = self
  def become(k) = ChosenBat.new(k)
end

# A value Struct, a Data and a class with its own `==`.
ChosenSpot = Struct.new(:x, :y)
ChosenMark = Data.define(:x)

class ChosenNear
  def initialize(x) = @x = x
  attr_reader :x

  def ==(other) = other.is_a?(ChosenNear) && (x - other.x).abs < 2
end

# A part that keeps one of them in a field.
class ChosenKeeper
  def initialize
    @now = nil
    @last = nil
  end

  attr_accessor :now, :last

  def take(one)
    @last = @now
    @now = one
  end

  def drop = @now = nil
  def best(one, other) = one && other ? (one.hp > other.hp ? one : other) : one || other
end

# A part no room holds.
class ChosenHero
  def initialize(game)
    @game = game
    @hp = 50
  end

  attr_accessor :hp

  def hurt(by) = @hp -= by * 2
  def worth = 7
end

# Links of a list of two classes.
class ChosenHook
  def initialize(n, after)
    @n = n
    @after = after
  end

  attr_accessor :n, :after

  def weight = @n
  def add(by) = @n += by
end

class ChosenBead
  def initialize(n, after, owner)
    @n = n
    @after = after
    @owner = owner
  end

  attr_accessor :n, :after, :owner

  def weight = @n * 2
  def add(by) = @n -= by
end

# A place given objects of two classes made as the game plays, nil and parts setup made among them.
class TestChoicesInRooms < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, *Object.constants.grep(/\AChosen/).map(&:to_s)]

  SMALL = { ChosenBat => 4, ChosenWall => 4, ChosenSpot => 6, ChosenMark => 6, ChosenNear => 6 }.freeze

  def test_a_place_given_objects_of_two_classes
    agrees("@foe = ChosenBat.new or ChosenWall.new", reads: %i[log], passes: 150, on: COMPILER, rooms: SMALL) do
      @foe = nil
      k = log = 0
      game_loop do
        k += 1
        @foe = ChosenBat.new(k) if k % 3 == 1
        @foe = ChosenWall.new(k, 4) if k % 5 == 2
        @foe = nil if k % 7 == 0
        @foe.hurt(2) if @foe
        log = ((log * 2) + (@foe ? @foe.hp + @foe.worth : 1)) % 100_003
      end
    end
  end

  def test_a_local_of_setup_never_nil
    agrees("foe = ChosenWall.new when it was a ChosenBat", reads: %i[log], passes: 150, on: COMPILER, rooms: SMALL) do
      foe = ChosenBat.new(3)
      k = log = 0
      game_loop do
        k += 1
        foe = k.even? ? foe.become(k) : foe.grow
        foe.hp += 1
        foe.hurt(1)
        foe = ChosenBat.new(foe.hp) if foe.is_a?(ChosenWall) && foe.thick < 5
        log = ((log * 2) + foe.hp + foe.worth) % 100_003
      end
    end
  end

  def test_locals_of_the_pass_and_a_loop
    agrees("one = flip ? bat : wall, in a loop", reads: %i[log], passes: 120, on: COMPILER, rooms: { ChosenBat => 16, ChosenWall => 16 }) do
      @kept = ChosenBat.new(9)
      k = log = 0
      game_loop do
        k += 1
        one = k.even? ? ChosenBat.new(k) : ChosenWall.new(k, 1)
        i = 0
        while i < 4
          two = one
          one = i == k % 4 ? @kept : one.grow
          one = one.become(i) if i == 2
          two.hurt(1)
          log = ((log * 2) + one.hp + two.hp) % 100_003
          i += 1
        end
        @kept = one
      end
    end
  end

  def test_a_local_given_one_changed_after_it_is_made_then_another
    agrees("one = ChosenBat.new; one.hurt; one = ChosenWall.new", reads: %i[log], passes: 30, on: COMPILER, rooms: SMALL) do
      @hero = ChosenHero.new(self)
      k = log = 0
      game_loop do
        k += 1
        one = ChosenBat.new(k)
        one.hurt(1)
        one = ChosenWall.new(2, 1) if k > 3
        one.hurt(1)
        two = ChosenWall.new(k, 2)
        two.hurt(1)
        two = @hero if k.even?
        two.hurt(1)
        log = ((log * 2) + one.hp + two.hp + two.worth) % 100_003
      end
    end
  end

  def test_held_by_two_places_and_let_go_of
    agrees("@a, @b, @c and swaps", reads: %i[log], passes: 200, on: COMPILER, rooms: SMALL) do
      @a = ChosenBat.new(1)
      @b = @a
      @c = nil
      k = log = 0
      game_loop do
        k += 1
        @c = @a if k % 4 == 1
        @a = ChosenWall.new(k, 3) if k % 4 == 2
        @b = ChosenBat.new(k) if k % 5 == 3
        @a, @b = @b, @a if k % 3 == 0
        @c = nil if k % 6 == 0
        @a = @c || @a
        @c&.hurt(1)
        @a.hp += 2
        same = @a.equal?(@b) ? 1 : 0
        log = ((log * 2) + @a.hp + @b.worth + (@c ? @c.hp : 3) + same) % 100_003
        log += 5 if @a == @c
        log += 9 if @c == @b
        log += 11 if @c != @a
      end
    end
  end

  def test_a_part_that_keeps_one
    agrees("keeper.take(one); keeper.best", reads: %i[log], passes: 200, on: COMPILER, rooms: SMALL) do
      keeper = ChosenKeeper.new
      k = log = 0
      game_loop do
        k += 1
        keeper.take(ChosenBat.new(k)) if k % 3 == 0
        keeper.take(ChosenWall.new(k, 2)) if k % 4 == 0
        keeper.drop if k % 11 == 0
        keeper.take(keeper.last) if k % 13 == 0
        best = keeper.best(keeper.now, keeper.last)
        best&.hurt(1)
        log = ((log * 2) + (best ? best.hp : 0) + (keeper.now&.worth || 4)) % 100_003
        log += 7 if keeper.now.is_a?(ChosenBat)
        keeper.now.thick += 1 if keeper.now.is_a?(ChosenWall)
      end
    end
  end

  def test_parts_and_objects_of_rooms_in_one_place
    agrees("@target = @hero, ChosenBat.new or nil", reads: %i[log h], passes: 150, on: COMPILER, rooms: SMALL) do
      @hero = ChosenHero.new(self)
      @wall = ChosenWall.new(8, 8)
      @target = nil
      k = log = h = 0
      game_loop do
        k += 1
        @target = @hero if k % 4 == 0
        @target = ChosenBat.new(k) if k % 4 == 1
        @target = @wall if k % 6 == 2
        @target = nil if k % 9 == 5
        if @target
          @target.hurt(1)
          @target.hp += 1 unless @target == @hero
        end
        kind = case @target
               when ChosenHero then 1
               when ChosenBat then @target.bat_only
               when ChosenWall then @target.thick
               when nil then 3
               end
        log = ((log * 2) + kind + (@target&.worth || 0)) % 100_003
        h = @hero.hp + @wall.hp
      end
    end
  end

  def test_values_of_two_classes
    agrees("@shape = Struct or Data", reads: %i[log], passes: 100, on: COMPILER, rooms: SMALL) do
      @shape = ChosenSpot.new(1, 2)
      @other = nil
      k = log = 0
      game_loop do
        k += 1
        @shape = k % 3 == 0 ? ChosenMark.new(k % 5) : ChosenSpot.new(k % 4, 1)
        @other = @shape if k % 4 == 0
        log *= 2
        log += 1 if @shape == @other
        log += 2 if @other == ChosenSpot.new(0, 1)
        log += 4 if ChosenMark.new(2) == @shape
        log += 8 if @shape.eql?(@other)
        log += 16 if @shape.equal?(@other)
        log += @shape.x
        log += @shape.y if @shape.is_a?(ChosenSpot)
        log %= 100_003
      end
    end
  end

  def test_a_class_with_its_own_equality
    agrees("@one == @two, one class with its own ==", reads: %i[log], passes: 100, on: COMPILER, rooms: SMALL) do
      @one = nil
      @two = ChosenNear.new(3)
      k = log = 0
      game_loop do
        k += 1
        @one = ChosenNear.new(k % 6) if k % 2 == 0
        @one = ChosenBat.new(k) if k % 5 == 0
        @one = nil if k % 7 == 0
        @two = k % 3 == 0 ? ChosenBat.new(1) : ChosenNear.new(k % 4)
        @two = @one if k % 11 == 0 && @one
        log *= 2
        log += 1 if @one == @two
        log += 2 if @two == @one
        log += 4 if @one != @two
        log += 8 if @one.nil? || @one === @two
        log += 16 if @two == nil
        log += 32 if @two.equal?(@one)
        case @one
        when @two then log += 64
        end
        case @two
        when @one then log += 128
        end
        log %= 100_003
      end
    end
  end

  LINKS = { ChosenHook => 12, ChosenBead => 12 }.freeze

  def test_a_list_of_two_classes
    agrees("hook.after = bead", reads: %i[log], passes: 150, on: COMPILER, rooms: LINKS) do
      @head = nil
      k = log = 0
      game_loop do
        k += 1
        @head = k.even? ? ChosenHook.new(k, @head) : ChosenBead.new(k, @head, nil)
        one = @head
        n = 0
        while one
          n += 1
          one.add(1)
          log = ((log * 2) + one.weight) % 100_003
          one.after = nil if n == 4
          one = one.after
        end
        @head = @head.after if k % 5 == 0
        @head.after = @head.after&.after if k % 7 == 0
        @head.owner = @head.after if @head.is_a?(ChosenBead)
        log += 3 if @head.is_a?(ChosenBead) && @head.owner.is_a?(ChosenHook)
      end
    end
  end

  def test_a_list_let_go_of_at_once_frees_every_link
    agrees("@head = nil with both rooms full of links", reads: %i[log], passes: 120, on: COMPILER, rooms: { ChosenHook => 6, ChosenBead => 6 }) do
      @head = nil
      k = log = 0
      game_loop do
        k += 1
        @head = k.even? ? ChosenHook.new(k, @head) : ChosenBead.new(k, @head, @head)
        @head = nil if k % 4 == 0
        log = ((log * 2) + (@head ? @head.weight : 1)) % 100_003
      end
    end
  end

  def test_a_field_that_starts_holding_parts_and_is_given_others
    agrees("bead.owner is a part no room holds, a hook or nil", reads: %i[log h], passes: 120, on: COMPILER, rooms: LINKS) do
      @hero = ChosenHero.new(self)
      @one = ChosenBead.new(1, nil, @hero)
      @two = ChosenBead.new(2, @one, nil)
      k = log = h = 0
      game_loop do
        k += 1
        @one = ChosenBead.new(k, @two, @hero) if k % 3 == 0
        @two.owner = @one.owner if k % 4 == 1
        @two = ChosenBead.new(k, nil, ChosenHook.new(k, nil)) if k % 5 == 0
        @one.owner = @two.owner if k % 7 == 0
        @one.owner = nil if k % 11 == 0
        @one.owner.hurt(1) if @one.owner.is_a?(ChosenHero)
        @two.owner.add(2) if @two.owner.is_a?(ChosenHook)
        same = @one.owner == @two.owner ? 1 : 0
        log = ((log * 2) + @one.weight + same + (@two.owner.equal?(@hero) ? 4 : 0)) % 100_003
        copy = @two.dup
        log += 5 if copy.owner.equal?(@two.owner)
        h = @hero.hp
      end
    end
  end

  def test_a_full_room_names_a_loop_through_both_classes
    stops("a loop of a hook and a bead", /ChosenHook objects is full.*loop.*`ChosenHook#after` holds a ChosenBead/m, passes: 20, on: COMPILER, rooms: { ChosenHook => 4, ChosenBead => 4 }) do
      @head = ChosenHook.new(0, nil)
      k = 0
      game_loop do
        k += 1
        one = ChosenHook.new(k, nil)
        one.after = ChosenBead.new(k, one, nil)
        one.after.after = ChosenHook.new(k, nil) if k > 100
        @head = one
      end
    end
  end

  # Each room is full, so its last slot's number is next to the other room's first.
  def test_nil_of_one_room_is_no_object_of_the_other
    agrees("@any == @wall, each room full", reads: %i[log], passes: 30, on: COMPILER, rooms: { ChosenBat => 3, ChosenWall => 3 }) do
      @bat = ChosenBat.new(1)
      @bat2 = ChosenBat.new(2)
      @bat3 = ChosenBat.new(3)
      @wall = ChosenWall.new(4, 1)
      @wall2 = ChosenWall.new(5, 1)
      @wall3 = ChosenWall.new(6, 1)
      @any = nil
      @sure = @bat
      @one = @bat
      @two = @wall
      k = log = 0
      game_loop do
        k += 1
        @bat.hp = @bat2.hp = @bat3.hp = k
        @wall.hp = @wall2.hp = @wall3.hp = k
        @one = k % 2 == 0 ? nil : @bat3
        @two = k % 3 == 0 ? nil : @wall3
        @any = k % 5 < 2 ? @bat3 : @wall3
        @any = @bat if k % 7 == 0
        @any = @wall if k % 11 == 0
        @sure = k % 5 < 2 ? @bat3 : @wall3
        log *= 2
        log += 128 if @sure == @one
        log += 256 if @sure == @two
        log += 512 if @sure.equal?(@two)
        log += 1024 if @sure != @one
        log += 1 if @any == @one
        log += 2 if @two == @any
        log += 4 if @any.equal?(@two)
        log += 8 if @any != @one
        @any = @one if k % 4 == 1
        @any = @two if k % 4 == 3
        log += 16 if @any.nil?
        log += 32 if @any.is_a?(ChosenBat)
        log += 64 if @any == @two
        log += @any ? @any.hp : 5
        log %= 100_003
      end
    end
  end

  def test_a_chain_of_places_that_start_nil_takes_few_builds
    built = 0
    game = proc do
      built += 1
      @a = nil
      @b = nil
      @c = nil
      @d = nil
      @e = nil
      k = 0
      game_loop do
        k += 1
        @a = k.even? ? ChosenBat.new(k) : ChosenWall.new(k, 1)
        @b = @a
        @c = @b
        @d = @c
        @e = @d
      end
    end
    built_program(:compiled, rooms: { ChosenBat => 16, ChosenWall => 16 }, &game)
    assert_operator built, :<=, 4
  end

  # A place given only what a test leaves of another: a place of one class, which a build before took as nil, or as the class
  # it was given first.
  def test_a_place_given_what_a_test_leaves
    agrees("@one = @any unless @any.is_a?(ChosenWall)", reads: %i[log], passes: 60, on: COMPILER, rooms: { ChosenBat => 8, ChosenWall => 8, ChosenHook => 8 }) do
      @any = nil
      @one = nil
      @two = ChosenBat.new(50)
      @hook = ChosenHook.new(1, nil)
      keeper = ChosenKeeper.new
      k = log = 0
      game_loop do
        k += 1
        log += (@one ? @one.hp : 3) + (@two ? @two.hp : 4) + (@hook.after ? @hook.after.hp : 5) + (keeper.now ? keeper.now.hp : 6)
        @two = ChosenBat.new(k) if k == 7
        @any = k.even? ? ChosenBat.new(k) : ChosenWall.new(k, 1)
        @any = nil if k % 5 == 0
        @one = @any unless @any.is_a?(ChosenWall)
        @two = @any unless @any.is_a?(ChosenWall)
        @hook.after = @any unless @any.is_a?(ChosenBat)
        keeper.now = @any unless @any.is_a?(ChosenBat)
        last = nil
        3.times do
          log += last ? last.hp : 7
          next if @any.is_a?(ChosenBat)

          last = @any
        end
        log %= 100_003
      end
    end
  end

  def test_a_part_made_once_below_the_first_read_of_its_place
    agrees("@one.hp, then @bat ||= ..., then @one = @bat", reads: %i[log], passes: 30, on: COMPILER, rooms: SMALL) do
      @one = ChosenWall.new(1, 2)
      @wall = ChosenWall.new(4, 2)
      @kept = @one
      k = log = 0
      game_loop do
        k += 1
        log += @one.hp + @one.worth
        @one = @wall if k % 3 == 0
        @bat ||= ChosenBat.new(3)
        (k.clamp(0, 2)).times { @one = @bat || @wall }
        @kept = @one if k.even?
        log = ((log * 2) + @kept.hp) % 100_003
      end
    end
    refused("@one.hp above @hero ||= ChosenHero.new(self)", /makes a ChosenHero, and a place that holds one of several objects can hold it before/, on: :compiled) do
      @one = ChosenHero.new(self)
      k = m = 0
      game_loop do
        k += 1
        m += @one.hp
        @hero ||= ChosenHero.new(self)
        @one = @hero if k == 4
      end
    end
  end

  def test_what_each_side_of_a_test_leaves_is_either_after_it
    agrees("if ... @foe = a bat else @foe = a wall end; @foe.worth", reads: %i[log], passes: 30, on: COMPILER, rooms: SMALL) do
      @foe = nil
      @other = nil
      k = log = 0
      game_loop do
        k += 1
        if k.even?
          @foe = ChosenBat.new(k)
          log += @foe.worth
        else
          @foe = ChosenWall.new(k, 3)
          log += @foe.worth
        end
        log += @foe.worth
        if @other.is_a?(ChosenBat)
          log += 1
        else
          log += @other.nil? ? 2 : 4
        end
        unless @other.is_a?(ChosenWall)
          log += @other ? @other.worth : 8
        end
        @other = k % 3 == 0 ? nil : @foe
        if @other
          @other.hurt(1)
        else
          @other = ChosenBat.new(1)
        end
        log += @other.worth
        log %= 100_003
      end
    end
  end

  def test_a_method_only_one_class_has
    stops("@foe.bat_only on a ChosenWall", /undefined method 'bat_only' for an instance of ChosenWall \(NoMethodError\)/, passes: 6, on: COMPILER) do
      @foe = ChosenBat.new(1)
      k = 0
      game_loop do
        k += 1
        @foe = ChosenWall.new(k, 1) if k == 4
        @foe.bat_only
      end
    end
  end

  def test_a_chain_of_places_takes_few_builds
    built = 0
    counted = proc do
      built += 1
      @a = nil
      @b = nil
      @c = nil
      @d = nil
      @e = ChosenBat.new(1)
      @a = @e
      k = 0
      game_loop do
        k += 1
        @d = @c
        @c = @b
        @b = @a
        @a = k.even? ? ChosenBat.new(k) : ChosenWall.new(k, 1)
        @e = @d if @d
      end
    end
    built_program(:compiled, rooms: { ChosenBat => 16, ChosenWall => 16 }, &counted)
    assert_operator built, :<=, 9
  end

  def test_given_to_a_verb_is_refused_and_so_is_a_once_that_gives_one
    refused("once { k > 2 ? bat : wall }", /gives a ChosenBat or a ChosenWall, which the game keeps in a room/, on: :compiled) do
      @a = ChosenBat.new(1)
      k = 0
      m = 0
      game_loop do
        k += 1
        @a = ChosenWall.new(k, 2) if k == 3
        x = once { @a }
        m += x.hp
      end
    end
  end
end
