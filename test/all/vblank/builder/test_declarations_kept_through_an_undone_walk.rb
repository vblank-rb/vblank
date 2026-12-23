# frozen_string_literal: true

require "test_helper"

# A thing shown as a sprite that steps right a pixel a pass.
LateDrop = Struct.new(:x, :y) do
  drawn_as :late_drop
end

# Some tables are declared by the line that first needs them: the walls a `blocked_by` stops
# against, and the rows a `face ..., showing:` picks among. The build walks some lines, takes back
# what the walk recorded and walks them again: the right side of `&&` or `||`, and a loop that
# turns out to be one the game runs. The table must still be there.
class TestDeclarationsKeptThroughAnUndoneWalk < Minitest::Test
  # The art and the room with a wall 16 pixels in, for a game block.
  def late_room(game)
    game.screen :tiled
    game.image(:late_drop, "#" => :white) { "########\n" * 8 }
    game.image(:late_wall, "#" => :blue) { "########\n" * 8 }
    game.tiles :walls, "#" => :late_wall, solid: ["#"]
    game.background :room, tiles: :walls, map: ["  #   "]
  end

  private def played(game, holding: nil)
    player = game_player
    player.hold(holding) if holding
    player.run(game.program(console: game_console), frames: 20)
    player
  end

  # The drop stops with its right edge at the wall.
  private def assert_stops_at_the_wall(game)
    assert_equal [8], played(game, holding: :a).pool(:drops, :x).compact
  end

  def test_walls_first_asked_for_on_the_right_of_and
    test = self
    game = VBlank.game("BLOCKED AND", consoles: [game_console]) do
      room = test.late_room(self)
      drops = Array.new(capacity: 2)
      drops.blocked_by(room)
      game_loop do
        drops << LateDrop.new(0, 0) if held(:a) && drops.size < 1
        drops.each { |d| d.x += 1 if d.can_move?(:right) }
      end
    end

    assert_stops_at_the_wall(game)
  end

  def test_walls_first_asked_for_on_the_right_of_or
    test = self
    game = VBlank.game("BLOCKED OR", consoles: [game_console]) do
      room = test.late_room(self)
      drops = Array.new(capacity: 2)
      drops.blocked_by(room)
      made = 0
      game_loop do
        if held(:b) || drops.size < 1
          drops << LateDrop.new(0, 0) if made == 0
          made = 1
        end
        drops.each { |d| d.x += 1 if d.can_move?(:right) }
      end
    end

    assert_stops_at_the_wall(game)
  end

  def test_walls_first_asked_for_inside_unless
    test = self
    game = VBlank.game("BLOCKED UNLESS", consoles: [game_console]) do
      room = test.late_room(self)
      drops = Array.new(capacity: 2)
      drops.blocked_by(room)
      game_loop do
        drops << LateDrop.new(0, 0) unless !held(:a) || drops.size >= 1
        drops.each { |d| d.x += 1 if d.can_move?(:right) }
      end
    end

    assert_stops_at_the_wall(game)
  end

  # The second Array is stopped by a room the first one has asked already.
  def test_two_arrays_stopped_by_one_room
    test = self
    game = VBlank.game("BLOCKED TWICE", consoles: [game_console]) do
      room = test.late_room(self)
      drops = Array.new(capacity: 2)
      drops.blocked_by(room)
      others = Array.new(capacity: 2)
      others.blocked_by(room)
      game_loop do
        drops << LateDrop.new(0, 0) if held(:a) && drops.size < 1
        others << LateDrop.new(0, 0) if held(:a) && others.size < 1
        drops.each { |d| d.x += 1 if d.can_move?(:right) }
        others.each { |d| d.x += 1 if d.can_move?(:right) }
      end
    end

    player = played(game, holding: :a)

    assert_equal [8], player.pool(:drops, :x).compact
    assert_equal [8], player.pool(:others, :x).compact
  end

  # The table of rows a pick reads, first asked for in a loop the walk goes round again.
  def test_a_pose_picked_in_a_loop_walked_again
    game = VBlank.game("PICKED", consoles: [game_console]) do
      screen :tiled
      image(:looks_left, "#" => :white) { "########\n" * 8 }
      image(:looks_right, "#" => :red) { "########\n" * 8 }
      hero = sprite :hero, facing: { left: :looks_left, right: :looks_right }, at: [16, 16]
      pick = 0
      game_loop do
        3.times do
          hero.face %i[right left], showing: pick
          break if held(:a)
        end
        pick = 1 if held(:b)
      end
    end

    assert_equal VBlank::Graphics::Color.resolve(:red), played(game).screen.pixel(20, 20)
  end

  public :late_room # the game blocks above call it back
end
