# frozen_string_literal: true

require "test_helper"

# A console keeps a background in a field of 32 or 64 cells each way, which comes round at its
# edge. A map narrower than its field has empty cells to that edge, and on a screen wider than the
# field its first columns come round again beside it: a room the size of an Advance's screen shows
# a second copy of its left side on a screen of 320 pixels. Such a map is given empty cells as far
# as the screen goes (Builder::Tiled), so the room shows once. Each game here plays on every
# console; the columns it checks are those the console's screen has.
class TestNarrowMapsOnWideScreens < Minitest::Test
  CONSOLES = %i[gba gbc snes genesis ps1 dos].freeze

  # An Advance's screen in cells and pixels: walls all round, empty inside.
  ROOM = Ractor.make_shareable([("#" * 30), *Array.new(18, "##{' ' * 28}#"), ("#" * 30)])
  ROOM_WIDTH = 240
  ROOM_HEIGHT = 160

  # A map with one wall column at its left and nothing else, +cols+ cells wide, so a column that
  # comes round shows as a wall.
  def self.marked(cols) = Array.new(20, "##{' ' * (cols - 1)}")

  def self.stone(builder)
    builder.instance_eval do
      image(:wall, "#" => :gray) { Array.new(8, "########").join("\n") }
      tiles :stone, "#" => :wall
    end
  end

  private def played(game, frames: 4)
    game_player.run(game.program(console: game_console, variant: VBlank::Testing.variant), frames: frames)
  end

  private def assert_wall(run, x, y) = refute_equal(0, run.screen.pixel(x, y), "a wall at (#{x}, #{y})")

  # Every column from +first+ to the screen's right edge is empty on row +y+, and there is nothing
  # to check on a screen narrower than +first+.
  private def assert_empty_right_of(run, first, y)
    (first...run.screen.width).each { |x| assert_equal 0, run.screen.pixel(x, y), "empty at (#{x}, #{y})" }
  end

  def test_a_room_as_big_as_an_advances_screen_shows_once
    test = self.class
    game = VBlank.game("NARROW", consoles: CONSOLES) do
      screen :tiled
      test.stone(self)
      background :room, tiles: :stone, map: ROOM
      game_loop {}
    end
    run = played(game)

    assert_wall run, 0, 0
    assert_empty_right_of run, ROOM_WIDTH, 0
    assert_empty_right_of run, ROOM_WIDTH, 80
    (ROOM_HEIGHT...run.screen.height).each { |y| assert_equal 0, run.screen.pixel(0, y), "empty at (0, #{y})" }
  end

  # A camera moved left and up of the map's start shows empty space there too.
  def test_the_room_put_in_the_middle_has_empty_space_on_every_side
    test = self.class
    game = VBlank.game("MIDDLE", consoles: CONSOLES) do
      screen :tiled
      test.stone(self)
      background :room, tiles: :stone, map: ROOM
      camera(-[(screen_width - ROOM_WIDTH) / 2, 0].max, -[(screen_height - ROOM_HEIGHT) / 2, 0].max)
      game_loop {}
    end
    run = played(game)
    left = [(run.screen.width - ROOM_WIDTH) / 2, 0].max
    top = [(run.screen.height - ROOM_HEIGHT) / 2, 0].max

    assert_wall run, left, top
    (0...left).each { |x| assert_equal 0, run.screen.pixel(x, top), "empty at (#{x}, #{top})" }
    assert_empty_right_of run, left + ROOM_WIDTH, top
    (0...top).each { |y| assert_equal 0, run.screen.pixel(left, y), "empty at (#{left}, #{y})" }
  end

  # A sky or a starfield drawn to come round is one field wide, and goes on coming round.
  def test_a_map_exactly_a_field_wide_still_repeats
    test = self.class
    game = VBlank.game("FIELDWIDE", consoles: CONSOLES) do
      screen :tiled
      test.stone(self)
      background :sky, tiles: :stone, map: test.marked(32)
      game_loop {}
    end
    run = played(game)

    assert_wall run, 0, 0
    assert_wall run, 256, 0 if run.screen.width > 256
  end

  # A map a game scrolls round comes round at the larger field on a wider screen, after a longer
  # gap than on the screens that fit the smaller one.
  def test_a_narrow_map_scrolled_round_comes_round_at_the_larger_field
    test = self.class
    game = VBlank.game("SCROLLED", consoles: CONSOLES) do
      screen :tiled
      test.stone(self)
      strip = background :strip, tiles: :stone, map: test.marked(30)
      strip.scroll_to 16, 0
      game_loop {}
    end
    run = played(game)

    assert_empty_right_of run, 240, 0 if run.screen.width > 256
  end

  # The empty cells are not the game's: a cell past the map as written is left alone, at a place
  # written in the program and at one worked out as it runs.
  def test_set_tile_past_the_written_map_changes_nothing
    test = self.class
    game = VBlank.game("PASTMAP", consoles: CONSOLES) do
      screen :tiled
      test.stone(self)
      room = background :room, tiles: :stone, map: ROOM
      room.set_tile 32, 2, "#"
      room.set_tile 5, 6, "#"
      col = 30
      game_loop do
        room.set_tile col, 4, "#"
        col += 1 if col < 39
      end
    end
    run = played(game, frames: 14)

    assert_wall run, 44, 52
    [20, 36].each { |y| assert_empty_right_of run, ROOM_WIDTH, y }
  end

  # A block of cells that crosses the edge of the map as written fills what is inside it.
  def test_a_block_of_cells_stops_at_the_edge_of_the_written_map
    test = self.class
    game = VBlank.game("BLOCKEDGE", consoles: CONSOLES) do
      screen :tiled
      test.stone(self)
      room = background :room, tiles: :stone, map: ROOM
      game_loop { room.fill_tiles 28, 8, 8, 1, "#" }
    end
    run = played(game)

    assert_wall run, 228, 68
    assert_empty_right_of run, ROOM_WIDTH, 68
  end

  # Past the written map there are no walls, as ever: a hero walks out of a room open on the right.
  def test_the_empty_cells_stop_nothing
    test = self.class
    game = VBlank.game("WALKOUT", consoles: CONSOLES) do
      screen :tiled
      test.stone(self)
      tiles :solid, "#" => :wall, solid: ["#"]
      room = background :room, tiles: :solid, map: ["#" * 30, *Array.new(19, " " * 30)]
      image(:man, "#" => :white) { Array.new(8, "########").join("\n") }
      hero = sprite :man, at: [200, 40]
      hero.blocked_by room
      game_loop { hero.move :right, by: 2 }
    end
    run = played(game, frames: 40)

    assert_operator run.sprites(:man).first.x, :>, 248
  end

  def test_a_second_map_shows_once_too
    test = self.class
    game = VBlank.game("TWOMAPS", consoles: CONSOLES) do
      screen :tiled
      test.stone(self)
      rooms = background :rooms, tiles: :stone, map: { first: test.marked(30), second: ROOM }
      game_loop { rooms.show_map :second }
    end
    run = played(game)

    assert_wall run, 100, 0
    assert_empty_right_of run, ROOM_WIDTH, 0
    assert_empty_right_of run, ROOM_WIDTH, 80
  end
end
