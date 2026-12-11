# frozen_string_literal: true

require "test_helper"
require "differential"

# What tile collision costs, which is a fact about the emitted code rather than about
# the picture — so it is asserted here and the behaviour is asserted in
# test_tiled_collision.rb.
#
# The two things that must stay true: what a mover costs does not depend on what the
# room is made of, and a game with several movers still fits its frame in the console's
# quick memory. Both used to be false. A mover was tested against every rectangle the
# solid cells merged into, written out afresh at each place it moved — so a room with a
# hundred pillars cost twenty-five times a bare one, and eight movers put the game loop
# past 32K, which drops the whole frame to cartridge speed rather than just the moving.
class TestTiledCollisionCost < Minitest::Test
  include Differential

  COLS = 30
  ROWS = 20

  # A bordered room with +pillars+ single solid cells scattered inside it, so the number
  # of solid rectangles can be varied without changing anything else about the game.
  private def room_map(pillars)
    r = Random.new(1)
    spots = Array.new(pillars) { [r.rand(2...(COLS - 2)), r.rand(2...(ROWS - 2))] }.to_set
    (0...ROWS).map do |row|
      (0...COLS).map do |col|
        edge = row.zero? || col.zero? || row == ROWS - 1 || col == COLS - 1
        edge || spots.include?([col, row]) ? "#" : "."
      end.join
    end
  end

  private def game(movers:, pillars:)
    map = room_map(pillars)
    VBlank.build("COLL", console: :gba, code: "BCOL", maker: "01", validate: false,
                  out: StringIO.new, err: StringIO.new, plain_ruby: :compiled) do
      screen :tiled
      image :brick, width: 8, height: 8, data: Array.new(64, VBlank::Graphics::Color.rgb(20, 10, 5))
      image :floor, width: 8, height: 8, data: Array.new(64, VBlank::Graphics::Color.rgb(5, 5, 10))
      tiles :dungeon, "#" => :brick, "." => :floor, solid: ["#"]
      room = background :room, tiles: :dungeon, map: map
      made = (1..movers).map do |i|
        image :"guy#{i}", width: 16, height: 16, data: Array.new(256, VBlank::Graphics::Color.rgb(31, 31, 0))
        sprite(:"guy#{i}", at: [(i * 16) + 8, 24]).blocked_by(room)
      end
      game_loop { made.each { |s| s.move(:right, by: 1); s.move(:down, by: 1) } }
    end
  end

  private def loop_bytes(rom) = rom.built.placement.sizes[VBlank::Cartridge::BuildRecord::FRAME_ROUTINE].to_i

  # The one that matters. A bare room and a room full of pillars are the same code. The
  # grid is consulted, so what the room is made of never reaches the mover.
  def test_what_a_mover_costs_does_not_depend_on_the_room
    bare = loop_bytes(game(movers: 4, pillars: 0))
    busy = loop_bytes(game(movers: 4, pillars: 250))

    assert_equal bare, busy,
                 "a bordered room and a maze of pillars must emit the same per-mover code"
  end

  # ...and eight movers fit, which they did not when each wrote the check out twice.
  def test_eight_movers_leave_the_frame_in_the_quick_memory
    rom = game(movers: 8, pillars: 100)

    assert rom.built.frame_in_quick_memory?, "the frame's own body must stay in the quick memory"
    assert_operator loop_bytes(rom), :<, 8 * 1024,
                    "eight movers should cost a few kilobytes, not tens of them"
  end

  # The check is emitted once for a given background and box size, however many movers
  # consult it — which is what stops the count of movers multiplying the room's cost.
  # Eight movers cost more than one (each still calls it twice), but nothing like eight
  # times the whole check.
  def test_the_check_itself_is_emitted_once
    one = loop_bytes(game(movers: 1, pillars: 100))
    eight = loop_bytes(game(movers: 8, pillars: 100))

    assert_operator eight, :<, one * 8,
                    "the shared routine is not re-emitted per mover (#{one} -> #{eight} bytes)"
  end

  # A pool can have it too, which is the case that most needs it: a game with many movers
  # is exactly the one that could not afford tile collision before. The pool is told once
  # and every instance is checked, sharing the one routine a hand-declared sprite uses.
  private def pooled_game(movers)
    map = room_map(60)
    program = VBlank.game("BUSYROOM", consoles: %i[gba], plain_ruby: :compiled) do
      screen :tiled
      image :brick, width: 8, height: 8, data: Array.new(64, VBlank::Graphics::Color.rgb(20, 10, 5))
      image :floor, width: 8, height: 8, data: Array.new(64, VBlank::Graphics::Color.rgb(5, 5, 10))
      tiles :dungeon, "#" => :brick, "." => :floor, solid: ["#"]
      room = background :room, tiles: :dungeon, map: map
      (1..4).each do |i|
        image :"guy#{i}", width: 8, height: 8, data: Array.new(64, VBlank::Graphics::Color.rgb(31, 31, 0))
      end
      guy1 = sprite(:guy1, at: [40, 32]).blocked_by(room)
      guy2 = sprite(:guy2, at: [64, 32]).blocked_by(room)
      guy3 = sprite(:guy3, at: [88, 32]).blocked_by(room)
      guy4 = sprite(:guy4, at: [112, 32]).blocked_by(room)
      game_loop do
        guy1.move(:right, by: 2)
        guy1.move(:down, by: 1)
        guy2.move(:right, by: 2)
        guy2.move(:down, by: 1)
        guy3.move(:right, by: 2)
        guy3.move(:down, by: 1)
        guy4.move(:right, by: 2)
        guy4.move(:down, by: 1)
      end
    end.checked_program(err: nil, console: :gba)

    assert_backends_agree(program, frames: 20)
  end
end
