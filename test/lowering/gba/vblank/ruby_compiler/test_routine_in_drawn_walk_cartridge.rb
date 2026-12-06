# frozen_string_literal: true

require "test_helper"
require "stringio"

# A thing drawn as a sprite, moved by a routine of its own that a walk of its Array calls.
RoutineWalkBox = Struct.new(:x, :y, :room_x, :room_y, :shade, keyword_init: true) do
  drawn_as :box
  narrow x: :half, y: :half, room_x: :half, room_y: :half, shade: :byte
end

# Puts each box where its spot falls against the view, in a method long enough to be a routine of its own.
class RoutineWalkMover
  def initialize = @boxes = Array.new(capacity: 4)
  def add(at) = @boxes << RoutineWalkBox.new(x: 240, y: 0, room_x: 10 + (at * 8), room_y: 20, shade: 0)
  def follow(view_x, view_y) = @boxes.each { |box| put(box, view_x, view_y) }

  def put(box, view_x, view_y)
    off = (view_x >= box.room_x + 8) || (view_x + 240 <= box.room_x) || (view_y >= box.room_y + 8)
    if off
      box.x = 240
      box.y = 0
      box.shade = 1
      box.shade += 1
    else
      box.x = box.room_x - view_x
      box.y = box.room_y - view_y
      box.shade = 3
      box.shade += 1
    end
  end
end

# A walk of an Array of things drawn as sprites whose body calls a routine, on the Advance's cartridge: the routine is
# given the thing the walk is on, so every thing is reached and not only the first.
class TestRoutineInDrawnWalkCartridge < Minitest::Test
  def test_every_thing_is_handed_to_the_routine_the_walk_calls
    rom = VBlank.build("WALKROUTINE", console: :gba, plain_ruby: :compiled, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      image :box, "#" => :red do
        (["#" * 8] * 8).join("\n")
      end
      mover = RoutineWalkMover.new
      n = 0
      game_loop do
        n += 1
        3.times { |at| mover.add(at) } if n == 2
        mover.follow(0, 0)
        halt if n == 8
      end
    end
    pool = rom.var_addresses.keys.map(&:to_s).grep(/\A__poolfield_(.*)__x__len\z/) { Regexp.last_match(1) }.first.to_sym
    played = Reference.new.run(rom.source_program, frames: 20)
    cartridge = VBlank::Diagnostics::Verifier.new(rom, frames: 20, vars: rom.var_addresses)

    assert_equal [nil, 26, 18, 10], played.pool(pool, :x)
    assert_equal played.pool(pool, :x), cartridge.pool(pool, :x)
  end
end
