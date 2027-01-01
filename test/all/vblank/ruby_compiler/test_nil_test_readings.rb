# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A nil test of a sprite is played by reading the game again, and its other side is walked for the
# first time then. What that side needs can take many readings to find. The game is played as Ruby
# plays it however many those are, or it is refused: it never keeps the build's answer for them.
class TestNilTestReadings < Minitest::Test
  include RubyAnswers

  class NumberHeld
    attr_accessor :hp

    def initialize(hp) = @hp = hp
    def act = @hp += 1
  end

  class HolderOfNumber
    attr_accessor :x, :held

    def initialize(x, held) = (@x = x; @held = held)
  end

  # The side of `if me` that the build leaves out keeps objects that hold objects, found one class
  # a reading.
  def test_a_nil_test_whose_other_side_takes_many_readings_is_played
    agrees("many readings behind a nil test", reads: %i[out], passes: 8, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      as = [HolderOfNumber.new(1, NumberHeld.new(2)), HolderOfNumber.new(3, NumberHeld.new(4))]
      pass = at = out = 0
      me = nil
      func(:give) { me = sprite :dot, at: [40, 20] }
      func :look do
        if me
          me.x += 1
          out += 1000
        else
          at = (at + 1) % 2
          as[at].held.act
          out += as[at].held.hp + as[at].x
        end
      end
      game_loop do
        pass += 1
        call :give if pass == 5
        call :look
      end
    end
  end

  class MoreForNumber < NumberHeld
    def act = @hp += 2
  end

  # The same game, where the field holds an object of one class or another.
  def test_a_nil_test_over_a_field_that_holds_two_classes_is_played
    agrees("two classes behind a nil test", reads: %i[out], passes: 8, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      as = [HolderOfNumber.new(1, NumberHeld.new(2)), HolderOfNumber.new(3, MoreForNumber.new(4))]
      pass = at = out = 0
      me = nil
      func(:give) { me = sprite :dot, at: [40, 20] }
      func :look do
        if me
          me.x += 1
          out += 1000
        else
          at = (at + 1) % 2
          as[at].held.act
          out += as[at].held.hp + as[at].x
        end
      end
      game_loop do
        pass += 1
        call :give if pass == 5
        call :look
      end
    end
  end

  # The field holds one class as setup leaves it and is given another behind the nil test, so the
  # room found early for the first is wrong, and dropped.
  def test_a_nil_test_over_a_field_that_is_given_another_class_is_played
    agrees("a class given behind a nil test", reads: %i[out], passes: 8, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      as = [HolderOfNumber.new(1, NumberHeld.new(2)), HolderOfNumber.new(3, NumberHeld.new(4))]
      other = MoreForNumber.new(20)
      pass = at = out = 0
      me = nil
      func(:give) { me = sprite :dot, at: [40, 20] }
      func :look do
        if me
          me.x += 1
          out += 1000
        else
          at = (at + 1) % 2
          as[at].held = other if pass == 3
          as[at].held.act
          out += as[at].held.hp + as[at].x
        end
      end
      game_loop do
        pass += 1
        call :give if pass == 5
        call :look
      end
    end
  end

  class Nib
    attr_accessor :v

    def initialize(v) = @v = v
  end

  class Pen
    attr_accessor :v, :nib

    def initialize(v) = (@v = v; @nib = Nib.new(v))
  end

  # One test is refused, so the build answers it, and a room found early is then dropped: the read
  # that drops it still knows the refused test is the build's to answer.
  def test_a_refused_test_stays_refused_where_a_wrong_room_is_dropped
    agrees("a refused test and a wrong room", reads: %i[out], passes: 8, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pens = [Pen.new(1), Pen.new(2)]
      as = [HolderOfNumber.new(1, NumberHeld.new(2)), HolderOfNumber.new(3, NumberHeld.new(4))]
      other = MoreForNumber.new(20)
      pass = at = ct = out = 0
      me = foe = nil
      func(:give) { me = sprite :dot, at: [40, 20] }
      func(:give2) { foe = sprite :dot, at: [40, 60] }
      func :look do
        if me
          me.x += 1
          out += 1000
        else
          at = (at + 1) % 2
          as[at].held = other if pass == 3
          as[at].held.act
          out += as[at].held.hp + as[at].x
        end
        if foe
          foe.x += 1
        else
          out += File.read("none").size
        end
      end
      game_loop do
        pass += 1
        ct = (ct + 1) % 2
        pens[ct].nib.v += 1
        call :give2 if pass == 1
        call :give if pass == 5
        call :look
      end
    end
  end

  # Each copy of the other side hands a fraction on to the name above it, which a reading learns
  # one name at a time: more readings than a trial takes.
  def test_a_nil_test_that_takes_more_readings_than_a_build_does_is_refused
    assert_operator VBlank::RubyCompiler::HandleTrial::MOST_READINGS, :<, 35, "the chain below must be longer than a trial"
    refused("a chain behind a nil test", /test_nil_test_readings\.rb:\d+: VBlank cannot build this test of a sprite/) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      v0, v1, v2, v3, v4, v5, v6, v7, v8, v9, v10, v11 = 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
      v12, v13, v14, v15, v16, v17, v18, v19, v20, v21, v22, v23 = 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
      v24, v25, v26, v27, v28, v29, v30, v31, v32, v33, v34, v35 = 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
      me = nil
      func(:give) { me = sprite :dot, at: [40, 20] }
      func :look do
        if me
          me.x += 1
        else
          v0 = v1
          v1 = v2
          v2 = v3
          v3 = v4
          v4 = v5
          v5 = v6
          v6 = v7
          v7 = v8
          v8 = v9
          v9 = v10
          v10 = v11
          v11 = v12
          v12 = v13
          v13 = v14
          v14 = v15
          v15 = v16
          v16 = v17
          v17 = v18
          v18 = v19
          v19 = v20
          v20 = v21
          v21 = v22
          v22 = v23
          v23 = v24
          v24 = v25
          v25 = v26
          v26 = v27
          v27 = v28
          v28 = v29
          v29 = v30
          v30 = v31
          v31 = v32
          v32 = v33
          v33 = v34
          v34 = v35
          v35 = 1.5
        end
      end
      game_loop do
        call :give
        call :look
      end
    end
  end
end
