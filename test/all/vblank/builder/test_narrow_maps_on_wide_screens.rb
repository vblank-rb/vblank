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

  # Walls and white stars, for a sky behind a room.
  def self.night(builder)
    stone(builder)
    builder.instance_eval do
      image(:star, "#" => :white) { Array.new(8, "########").join("\n") }
      tiles :night, "#" => :wall, "*" => :star
    end
  end

  private def played(game, frames: 4)
    game_player.run(game.program(console: game_console, variant: VBlank::Testing.variant), frames: frames)
  end

  private def assert_wall(run, x, y) = refute_equal(0, run.screen.pixel(x, y), "a wall at (#{x}, #{y})")

  private def assert_star(run, x, y)
    return if x >= run.screen.width

    assert_equal VBlank::Graphics::Color.resolve(:white), run.screen.pixel(x, y), "a star at (#{x}, #{y})"
  end

  private def assert_blank(run, x, y)
    return if x >= run.screen.width

    assert_equal 0, run.screen.pixel(x, y), "empty at (#{x}, #{y})"
  end

  # Every column from +first+ to the screen's right edge is empty on row +y+, and there is nothing
  # to check on a screen narrower than +first+.
  private def assert_empty_right_of(run, first, y)
    (first...run.screen.width).each { |x| assert_equal 0, run.screen.pixel(x, y), "empty at (#{x}, #{y})" }
  end

  # Every row from +first+ to the screen's bottom edge is empty in column +x+.
  private def assert_empty_below(run, first, x)
    (first...run.screen.height).each { |y| assert_equal 0, run.screen.pixel(x, y), "empty at (#{x}, #{y})" }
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
      game_loop do
        room.fill_tiles 28, 8, 8, 1, "#"
        room.fill_tiles 3, 18, 1, 6, "#"
      end
    end
    run = played(game)

    assert_wall run, 228, 68
    assert_empty_right_of run, ROOM_WIDTH, 68
    assert_wall run, 28, 148
    assert_empty_below run, ROOM_HEIGHT, 28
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

  # A sky exactly a field wide beside a narrower room, which takes a wider field on a wide screen:
  # the sky goes on coming round, and a change to one of its cells shows everywhere the sky does,
  # written in the program, worked out as it runs or picked.
  def test_a_field_wide_sky_behind_a_narrow_room
    skip_on_gbc "the Color shows one background at a time"
    test = self.class
    game = VBlank.game("SKYANDROOM", consoles: CONSOLES) do
      screen :tiled
      test.night(self)
      sky = background :sky, tiles: :night, map: test.marked(32)
      background :room, tiles: :stone, map: [*Array.new(19, " " * 30), "#" * 30]
      col = 3
      scroll = 0
      game_loop do
        col += 1 if col < 30
        scroll += 24 if scroll < 264
        sky.set_tile 2, 2, "*"
        sky.set_tile col, 4, "*"
        sky.set_tile 5, 12, ["#", "*"][col.clamp(0, 1)]
        sky.scroll_to scroll, 0
      end
    end
    run = played(game, frames: 34)

    # Scrolled once round the sky and eight pixels on: cell (2, 2) is at x 8, and 256 further on.
    star = run.screen.pixel(12, 20)
    wall = run.screen.pixel(250, 0) if run.screen.width > 250
    assert_star run, 12, 20
    [[268, 20], [44, 36], [284, 36], [36, 100], [292, 100]].each { |x, y| assert_star run, x, y }
    refute_equal star, wall, "the sky's wall column comes round" if wall
    assert_blank run, 244, 156
  end

  # A block of cells written at once, and one put back to the map, show the same way.
  def test_a_block_of_a_field_wide_sky_shows_everywhere_the_sky_does
    skip_on_gbc "the Color shows one background at a time"
    test = self.class
    game = VBlank.game("SKYBLOCKS", consoles: CONSOLES) do
      screen :tiled
      test.night(self)
      sky = background :sky, tiles: :night, map: test.marked(32)
      background :room, tiles: :stone, map: [*Array.new(19, " " * 30), "#" * 30]
      time = 0
      game_loop do
        time += 1
        sky.fill_tiles 1, 6, 3, 2, "*"
        sky.fill_tiles 3, 10, 2, 1, "*" if time == 3
        sky.restore_cells 3, 10, 1, 1 if time == 6
      end
    end
    run = played(game, frames: 10)

    [[12, 52], [268, 52], [36, 84], [292, 84]].each { |x, y| assert_star run, x, y }
    [[28, 84], [284, 84]].each { |x, y| assert_blank run, x, y }
  end

  # A scene with a narrow room and a scene with a field-wide sky use the same layer in turn.
  def test_a_narrow_room_and_a_field_wide_sky_take_turns
    frames_shown = { 6 => :sky, 12 => :room }
    frames_shown.each do |frames, shown|
      test = self.class
      sky_map = Ractor.make_shareable(test.marked(32))
      game = VBlank.game("TAKETURNS", consoles: CONSOLES) do
        screen :tiled
        test.stone(self)
        scene(:inside) { background :room, tiles: :stone, map: ROOM }
        scene(:outside) { background :sky, tiles: :stone, map: sky_map }
        time = 0
        state = :inside
        game_loop do
          time += 1
          state = :outside if time == 4
          state = :inside if time == 8
          case state
          when :inside then call :inside
          when :outside then call :outside
          end
        end
      end
      run = played(game, frames: frames)

      if shown == :sky
        assert_wall run, 0, 80
        assert_wall run, 256, 80 if run.screen.width > 256
        assert_blank run, 236, 80
      else
        assert_wall run, 236, 80
        assert_empty_right_of run, ROOM_WIDTH, 80
      end
    end
  end

  # The field given to the room comes round at its own width, wider than the room and the screen.
  # Every pass is held to the interpreter's picture, through one round and more, with cells
  # changed as it goes.
  def test_a_room_scrolled_comes_round_as_wide_as_the_field_it_was_given
    test = self.class
    [30, 40].each do |passes|
      game = VBlank.game("ROUND", consoles: CONSOLES) do
        screen :tiled
        test.stone(self)
        room = background :room, tiles: :stone, map: ROOM
        x = 0
        game_loop do
          x += 16 if x < 528
          room.set_tile 29, 10, "#"
          room.set_tile x.clamp(0, 29), 12, "#"
          room.scroll_to x, 0
        end
      end
      run = played(game, frames: passes)
      next unless run.screen.width > 256

      if passes == 30
        # Scrolled 400 or so: the room's left wall has come round to the middle of the screen.
        left = 512 - run[:x]
        assert_wall run, left + 4, 80
        assert_blank run, left - 4, 80
      else
        # Scrolled 528: sixteen pixels into the second round.
        assert_wall run, 220, 80
        assert_blank run, 236, 80
        assert_blank run, 300, 80
      end
    end
  end

  # A scene with a narrow room and a scene with a map that fills a wider field take turns on one
  # layer.
  def test_a_narrow_room_and_a_wider_map_take_turns
    [6, 12].each do |frames|
      test = self.class
      wide = Ractor.make_shareable(test.marked(48))
      game = VBlank.game("WIDETURNS", consoles: CONSOLES) do
        screen :tiled
        test.stone(self)
        scene(:inside) { background :room, tiles: :stone, map: ROOM }
        scene(:outside) { background :far, tiles: :stone, map: wide }
        time = 0
        state = :inside
        game_loop do
          time += 1
          state = :outside if time == 4
          state = :inside if time == 8
          case state
          when :inside then call :inside
          when :outside then call :outside
          end
        end
      end
      run = played(game, frames: frames)

      if frames == 6
        assert_wall run, 0, 80
        assert_blank run, 236, 80
        assert_blank run, 260, 80
      else
        assert_wall run, 236, 80
        assert_empty_right_of run, ROOM_WIDTH, 80
      end
    end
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
