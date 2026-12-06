# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A thing drawn as a sprite, handed to a routine by a walk of its Array.
CalledWalkBox = Struct.new(:x, :y, :room_x, :shade, keyword_init: true) do
  drawn_as :box
  narrow x: :half, y: :half, room_x: :half, shade: :byte
end

# Keeps boxes and adds up where each one stands, in a routine of its own that the walk of the boxes calls.
class CalledWalkMover
  attr_reader :standing_sum

  def initialize
    @boxes = Array.new(capacity: 4)
    @standing_sum = 0
  end

  def add(at) = @boxes << CalledWalkBox.new(x: 240, y: 0, room_x: 10 + (at * 8), shade: 0)
  def follow(view_x) = @boxes.each { |box| put(box, view_x) }

  def put(box, view_x)
    off = (view_x >= box.room_x + 8) || (view_x + 240 <= box.room_x)
    if off
      box.x = 240
      box.shade = 1
      box.shade += 1
    else
      box.x = box.room_x - view_x
      box.shade = 3
      box.shade += 1
    end
    @standing_sum += box.x
  end
end

# A walk of an Array of things drawn as sprites whose body calls a routine, on every run: the routine is given the thing
# the walk is on, each time round, and not the first thing again.
class TestRoutineInDrawnWalk < Minitest::Test
  include RubyAnswers

  def test_every_thing_is_handed_to_the_routine_the_walk_calls
    program = built_program(:compiled) do
      screen :tiled
      image(:box, "#" => :red) { Minitest::Test::SOLID_TILE }
      mover = CalledWalkMover.new
      n = 0
      sum = 0
      game_loop do
        n += 1
        3.times { |at| mover.add(at) } if n == 2
        mover.follow(0)
        sum = mover.standing_sum
      end
    end

    # From the second pass the three stand at 10, 18 and 26 and each pass adds all three.
    assert_equal (10 + 18 + 26) * 7, game_player.run(program, frames: 8)[:sum]
  end
end
