# frozen_string_literal: true

require "test_helper"
require "differential"

# A background of one scene written while another scene is up. The write is to that background
# alone: nothing of the screen up changes, and its scene, come back to, puts it up as declared
# (Reference#take_over). A console keeps one layer for the backgrounds of several scenes, so a
# write must not reach the layer while it holds another's. The other cartridge lowerings write the
# layer whichever scene is up, so this is held to the PlayStation.
#
# In every game, scene one is up from the first pass, two from pass 4, one from pass 8 and two from
# pass 12, and the frames looked at are inside each stretch. A scene's background is written only
# once its scene has run: before that, the name it is kept in is still nil, as in any Ruby.
# A room whose background game code can write by the room's name, before the room has run.
class RoomWithMapsAcrossScenes < VBlank::Scene
  attr_reader :ground

  def initialize(maps)
    @ground = background(:held_ground, tiles: :ground, map: maps)
  end

  def update = nil
end

class TestBackgroundWritesAcrossScenesOnThePlayStation < Minitest::Test
  include Differential

  FRAMES = [3, 6, 10, 13].freeze

  # A map +columns+ by +rows+ of +keys+ in diagonal stripes, so a changed cell or a scroll shows.
  def self.striped(columns, rows, keys)
    Array.new(rows) do |row|
      Array.new(columns) { |column| keys[((column + row) / 3) % keys.length] }.join
    end
  end

  def tileset(builder)
    builder.instance_eval do
      { "g" => :green, "r" => :red, "b" => :blue, "w" => :white }.each do |key, color|
        image(:"#{key}_tile", "#" => color) { SOLID_TILE }
      end
      tiles :ground, "g" => :g_tile, "r" => :r_tile, "b" => :b_tile, "w" => :w_tile
    end
  end

  private def stripes(keys, columns: 40, rows: 32) = self.class.striped(columns, rows, keys)

  private def program(&block)
    VBlank.game("ACROSS SCENES", consoles: [game_console], &block)
          .program(console: game_console, variant: VBlank::Testing.variant)
  end

  private def assert_agrees(prog, name)
    FRAMES.each { |frames| assert_backends_agree(prog, frames: frames, name: name) }
  end

  # Cells and a scroll of each scene's background while the other scene is up, +one+ and +two+
  # their maps.
  private def cells_of_each_written(one, two)
    test = self
    program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      first = nil
      second = nil
      scene(:one) { first = background :one_ground, tiles: :ground, map: one }
      scene(:two) { second = background :two_ground, tiles: :ground, map: two }
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        mode = 0 if pass == 8
        mode = 1 if pass == 12
        if pass == 5
          first.set_tile 4, 4, "w"
          first.set_tile 8, 4, "r"
          first.scroll_to 6, 6
        end
        if pass == 9
          second.set_tile 2, 2, "w"
          second.set_tile 6, 2, "w"
          second.scroll_to 3, 5
        end
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
  end

  def test_cells_of_a_scene_down_leave_the_screen_up_as_it_is
    assert_agrees(cells_of_each_written(stripes(%w[g r]), stripes(%w[b g])), "XSCN")
  end

  def test_cells_of_a_big_map_down_leave_an_ordinary_one_as_it_is
    big = stripes(%w[g r], columns: 100, rows: 40)
    assert_agrees(cells_of_each_written(big, stripes(%w[b g])), "XSBG")
  end

  def test_cells_of_an_ordinary_map_down_leave_a_big_one_as_it_is
    big = stripes(%w[b g], columns: 100, rows: 40)
    assert_agrees(cells_of_each_written(stripes(%w[g r]), big), "XSOB")
  end

  def test_blocks_of_cells_of_a_scene_down_leave_the_screen_up_as_it_is
    test = self
    one = stripes(%w[g r])
    two = stripes(%w[b g])
    prog = program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      first = nil
      second = nil
      scene(:one) { first = background :one_ground, tiles: :ground, map: one }
      scene(:two) { second = background :two_ground, tiles: :ground, map: two }
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        mode = 0 if pass == 8
        mode = 1 if pass == 12
        first.fill_tiles 8, 4, 3, 2, "r" if pass == 5
        second.fill_tiles 6, 2, 3, 2, "w" if pass == 9
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
    assert_agrees(prog, "XSBL")
  end

  # A map handed to the background of a scene down, and a cell of it, wait with the scene. +one+ and
  # +two+ are each two maps.
  private def maps_of_each_handed(one, two)
    test = self
    program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      first = nil
      second = nil
      scene(:one) { first = background :one_ground, tiles: :ground, map: one }
      scene(:two) { second = background :two_ground, tiles: :ground, map: two }
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        mode = 0 if pass == 8
        mode = 1 if pass == 12
        if pass == 5
          first.show_map :b
          first.set_tile 3, 3, "g"
        end
        second.show_map :d if pass == 9
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
  end

  def test_a_map_handed_to_a_scene_down_waits_for_it
    one = { a: stripes(%w[g r]), b: stripes(%w[r w]) }
    two = { c: stripes(%w[b g]), d: stripes(%w[w b]) }
    assert_agrees(maps_of_each_handed(one, two), "XSMP")
  end

  def test_a_map_of_another_size_handed_to_a_scene_down_waits_for_it
    one = { a: stripes(%w[g r]), b: stripes(%w[r w], columns: 100, rows: 40) }
    two = { c: stripes(%w[b g], columns: 100, rows: 40), d: stripes(%w[w b], columns: 10, rows: 8) }
    assert_agrees(maps_of_each_handed(one, two), "XSSZ")
  end

  # A routine both scenes call writes the background of the first: only while its own scene is up
  # does anything change.
  def test_a_routine_both_scenes_call_writes_its_own_scene_alone
    test = self
    ground = stripes(%w[g r])
    sky = stripes(%w[b g])
    prog = program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      first = nil
      scene(:one) do
        first = background :one_ground, tiles: :ground, map: ground
        call :mark
      end
      func(:mark) do
        first.set_tile 4, pass % 8, "w"
        first.set_tile 9, pass % 8, "w" if pass == 6
      end
      scene(:two) do
        background :two_ground, tiles: :ground, map: sky
        call :mark
      end
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        mode = 0 if pass == 8
        mode = 1 if pass == 12
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
    assert_agrees(prog, "XSFN")
  end

  # A scene with two layers and one with one: each write of the first, to either layer, waits.
  def test_cells_of_either_layer_of_a_scene_down_wait_for_it
    test = self
    maps = [stripes(%w[g r]), stripes(["g", " "]), stripes(%w[b g])]
    prog = program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      back = nil
      front = nil
      scene(:one) do
        back = background :back, tiles: :ground, map: maps[0]
        front = background :front, tiles: :ground, map: maps[1]
      end
      scene(:two) { background :sky, tiles: :ground, map: maps[2] }
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        mode = 0 if pass == 8
        mode = 1 if pass == 12
        if pass == 5
          front.set_tile 2, 2, "w"
          back.set_tile 3, 3, "w"
          front.scroll_to 4, 4
          back.scroll_to 2, 2
        end
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
    assert_agrees(prog, "XSLY")
  end

  # A status bar of a scene down: its cells and its row wait, and the bar up stays as it is.
  def test_a_status_bar_of_a_scene_down_waits_for_it
    test = self
    bars = [stripes(%w[g r], columns: 32, rows: 4), stripes(%w[b w], columns: 32, rows: 4)]
    fields = [stripes(%w[r b]), stripes(%w[g w])]
    prog = program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      first = nil
      second = nil
      scene(:one) do
        background :one_field, tiles: :ground, map: fields[0]
        first = status_bar :one_bar, tiles: :ground, map: bars[0], top: 128
      end
      scene(:two) do
        background :two_field, tiles: :ground, map: fields[1]
        second = status_bar :two_bar, tiles: :ground, map: bars[1], top: 112
      end
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        mode = 0 if pass == 8
        mode = 1 if pass == 12
        second.set_tile 1, 0, "r" if pass == 9
        if pass == 5
          first.set_tile 2, 1, "w"
          first.move_to 96
        end
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
    assert_agrees(prog, "XSBR")
  end

  # Two maps of +columns+ by +rows+ that differ in their colors.
  private def two_maps(columns, rows)
    { a: stripes(%w[g r], columns: columns, rows: rows), b: stripes(%w[r w], columns: columns, rows: rows) }
  end

  # Scene one has a background of two maps, and scene two is a menu with none. The other map is
  # asked for while the menu is up, by the game loop or by the menu's own code.
  private def map_handed_over_while_a_menu_is_up(columns, rows, from_the_menu:)
    test = self
    maps = two_maps(columns, rows)
    from_the_loop = !from_the_menu
    program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      first = nil
      scene(:one) { first = background :one_ground, tiles: :ground, map: maps }
      scene(:two) { first.show_map :b if from_the_menu && pass == 5 }
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        mode = 0 if pass == 8
        mode = 1 if pass == 12
        first.show_map :b if from_the_loop && pass == 5
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
  end

  def test_a_map_handed_over_stays_off_a_menu_with_no_background
    assert_agrees(map_handed_over_while_a_menu_is_up(32, 30, from_the_menu: false), "XSMN")
    assert_agrees(map_handed_over_while_a_menu_is_up(100, 40, from_the_menu: false), "XSMNB")
  end

  def test_a_scene_that_shows_another_scenes_map_from_its_own_code_keeps_its_picture
    assert_agrees(map_handed_over_while_a_menu_is_up(32, 30, from_the_menu: true), "XSMC")
    assert_agrees(map_handed_over_while_a_menu_is_up(100, 40, from_the_menu: true), "XSMCB")
  end

  # Scene one has two layers and scene two one with holes, so the plane of scene one's back layer is
  # not one scene two uses. A map handed to it must not show through the holes.
  private def map_handed_under_a_layer_with_holes(columns, rows)
    test = self
    maps = two_maps(columns, rows)
    front = stripes(["g", " "], columns: columns, rows: rows)
    sky = stripes(["b", " "], columns: columns, rows: rows)
    program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      back = nil
      scene(:one) do
        back = background :back, tiles: :ground, map: maps
        background :front, tiles: :ground, map: front
      end
      scene(:two) { background :sky, tiles: :ground, map: sky }
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        mode = 0 if pass == 8
        mode = 1 if pass == 12
        back.show_map :b if pass == 5
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
  end

  def test_a_map_handed_over_does_not_show_through_the_scene_up
    assert_agrees(map_handed_under_a_layer_with_holes(32, 30), "XSHL")
    assert_agrees(map_handed_under_a_layer_with_holes(100, 40), "XSHLB")
  end

  # The room is named from the first pass and first run on pass 4.
  private def written_before_its_scene_has_run(columns, rows)
    test = self
    maps = two_maps(columns, rows)
    program do
      screen :tiled
      test.tileset(self)
      room = scene RoomWithMapsAcrossScenes, maps
      pass = 0
      game_loop do
        pass += 1
        if pass == 1
          room.ground.show_map :b
          room.ground.set_tile 3, 3, "w"
          room.ground.scroll_to 5, 5
        end
        room.update if pass >= 4
      end
    end
  end

  def test_a_write_before_any_scene_has_run_shows_nothing
    assert_agrees(written_before_its_scene_has_run(32, 30), "XSEA")
    assert_agrees(written_before_its_scene_has_run(100, 40), "XSEAB")
  end
end
