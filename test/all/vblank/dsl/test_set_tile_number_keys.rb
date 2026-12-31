# frozen_string_literal: true

require "test_helper"
require "differential"
require "compiled_game"

# A tileset keyed by whole numbers: a number the game works out as it runs draws the tile it is the
# key of, as the same number written in the program does. A number that is no key leaves the cell as
# it was. A tileset with any other key in it keeps the older meaning, a place among the keys.
class TestSetTileNumberKeys < Minitest::Test
  include Differential
  include CompiledGame

  COLORS = %i[red green blue white].freeze
  SHEET = VBlank.root.join("examples/assets/tiles.png").to_s # cell 0 is brick, cell 1 is floor

  # The rows of cells the games below write: by the worked-out number, and by the same number
  # written.
  WORKED_OUT = 1
  WRITTEN = 3

  # The art and the tileset of +keys+, the first key's tile red, then green, blue and white.
  def self.draw_tiles(game, keys, name: :set, **options)
    game.instance_eval do
      keys.each_index { |n| image(:"#{name}_#{n}", "#" => COLORS[n]) { Minitest::Test::SOLID_TILE } }
      tiles name, keys.each_with_index.to_h { |key, n| [key, :"#{name}_#{n}"] }.merge(options)
    end
  end

  # A field of +keys+' last tile. Each pass works one of +numbers+ out and writes it in the next
  # cell of a row; the ones that are keys are written in the program too, in a row below.
  private def field_game(keys, numbers, across: 32, held: false, written: true)
    compiled_game("NUMBERKEYS") do
      screen :tiled
      TestSetTileNumberKeys.draw_tiles(self, keys)
      field = background :field, tiles: :set, map: Array.new(20) { [keys.last] * across }, held: held
      asked = table :asked, numbers, width: :word
      numbers.each_with_index { |number, at| field.set_tile at, WRITTEN, number if written && keys.include?(number) }
      at = 0
      game_loop do
        if at < numbers.length
          field.set_tile at, WORKED_OUT, asked[at]
          at += 1
        end
      end
    end
  end

  private def colors_of_row(screen, row, count)
    named = COLORS.to_h { |color| [Color.resolve(color), color] }
    Array.new(count) { |col| named[screen.pixel((col * 8) + 4, (row * 8) + 4)] }
  end

  # +shown+ is each number and the colour its cell must show. A number that is no key shows the
  # field's own tile.
  private def assert_numbers_show(shown, keys, **options)
    program = field_game(keys, shown.keys, **options)
    screen = game_player.run(program, frames: shown.length + 3).screen

    assert_equal shown.values, colors_of_row(screen, WORKED_OUT, shown.length), "worked out"
    assert_equal shown.values, colors_of_row(screen, WRITTEN, shown.length), "written in the program"
    assert_backends_agree(program, frames: shown.length + 3, name: "NUMBERKEYS")
  end

  def test_keys_that_are_their_own_places
    assert_numbers_show({ 0 => :red, 1 => :green, 2 => :blue, 3 => :blue, -1 => :blue }, [0, 1, 2])
  end

  def test_keys_that_start_past_nought
    assert_numbers_show({ 10 => :red, 11 => :green, 12 => :blue, 0 => :blue, 1 => :blue, 9 => :blue, 13 => :blue }, [10, 11, 12])
  end

  def test_keys_out_of_order
    assert_numbers_show({ 0 => :green, 1 => :red, 2 => :blue }, [1, 0, 2])
  end

  def test_keys_with_gaps
    assert_numbers_show({ 2 => :red, 4 => :green, 9 => :blue, 0 => :blue, 1 => :blue, 3 => :blue, 5 => :blue }, [2, 4, 9])
  end

  def test_keys_far_apart
    assert_numbers_show({ 0 => :red, 5000 => :green, 60_000 => :blue, 1 => :blue, 2 => :blue, 4999 => :blue, 5001 => :blue },
                        [0, 5000, 60_000])
  end

  def test_negative_keys
    assert_numbers_show({ -3 => :red, 2 => :green, 0 => :blue, 1 => :blue, -4 => :blue }, [-3, 2, 7])
    assert_numbers_show({ -500 => :red, -499 => :green, -1 => :blue, 0 => :blue, 1 => :blue, -501 => :blue }, [-500, -499, -1])
  end

  def test_a_background_that_holds_its_changes
    program = field_game([5000, 11, 12], [11, 5000, 1, 0], held: true, written: false)

    assert_equal %i[green red blue blue], colors_of_row(game_player.run(program, frames: 7).screen, WORKED_OUT, 4)
    assert_backends_agree(program, frames: 7, name: "NUMBERHELD")
  end

  # A map of more cells than a console's grid holds, whose cells come into view as it moves.
  def test_a_big_map
    assert_numbers_show({ 11 => :green, 5000 => :red, 1 => :blue, 0 => :blue }, [5000, 11, 12], across: 80)
  end

  def test_a_number_added_up_as_the_game_runs
    { [0, 1] => [1, :green], [10, 11, 12] => [11, :green], [1, 0] => [1, :red] }.each do |keys, (number, color)|
      program = compiled_game("ADDEDUP") do
        screen :tiled
        TestSetTileNumberKeys.draw_tiles(self, keys)
        field = background :field, tiles: :set, map: Array.new(20) { [keys.first] * 32 }
        digit = 0
        game_loop do
          digit = 1
          field.set_tile 0, 0, number
          field.set_tile 1, 0, (number - 1) + digit
        end
      end
      screen = game_player.run(program, frames: 4).screen

      assert_equal [color, color], colors_of_row(screen, 0, 2), "keys #{keys}"
      assert_backends_agree(program, frames: 4, name: "ADDEDUP")
    end
  end

  # A call that changes the game as it answers runs once for the cell, however the keys lie, on a
  # background with walls too.
  class Dice
    attr_reader :rolls

    def initialize
      @rolls = 0
    end

    def roll
      @rolls += 1
      (@rolls * 10) + 1
    end
  end

  def test_a_number_a_call_works_out_is_asked_for_once
    [false, true].each do |walls|
      program = compiled_game("ROLLED") do
        screen :tiled
        TestSetTileNumberKeys.draw_tiles(self, [21, 11, 5000], solid: walls ? [5000] : [])
        field = background :field, tiles: :set, map: Array.new(20) { [5000] * 32 }
        image(:hero, "#" => :white) { Minitest::Test::SOLID_TILE }
        sprite(:hero, at: [80, 80]).blocked_by(field) if walls
        dice = Dice.new
        rolls = 0
        game_loop do
          if rolls < 2
            field.set_tile rolls, 0, dice.roll
            rolls = dice.rolls
          end
        end
      end
      played = game_player.run(program, frames: 5)

      assert_equal 2, played[:rolls]
      assert_equal %i[green red blue], colors_of_row(played.screen, 0, 3), "walls: #{walls}"
    end
  end

  # The wall goes with the tile: 11 is a wall. Tick 10 opens the door and puts a wall down past it,
  # by worked-out numbers.
  private def door_game(opens_with:)
    compiled_game("NUMBERDOOR") do
      screen :tiled
      TestSetTileNumberKeys.draw_tiles(self, [11, 10, -5000], solid: [11])
      image(:hero, "#" => :white) { Minitest::Test::SOLID_TILE }
      hero = sprite :hero, at: [16, 16]
      room = background :room, tiles: :set, map: Array.new(5) { |r| Array.new(10) { |c| r == 2 && c == 4 ? 11 : 10 } }
      hero.blocked_by room
      asked = table :asked, [opens_with, 11]
      tick = 0
      game_loop do
        wait_vblank
        tick += 1
        if tick == 10
          room.set_tile 4, 2, asked[tick - 10]
          room.set_tile 8, 2, asked[tick - 9]
        end
        hero.move :right, by: 2
      end
    end
  end

  def test_a_wall_goes_with_the_tile_a_worked_out_number_names
    [10, -5000].each do |floor|
      screen = game_player.run(door_game(opens_with: floor), frames: 40).screen

      assert_equal Color.resolve(:white), screen.pixel(60, 20), "through the open door, up to the new wall"
      assert_equal Color.resolve(:red), screen.pixel(68, 20), "the new wall"
    end
  end

  def test_a_number_that_is_no_key_leaves_the_wall
    [0, 1, 2, 12].each do |number|
      screen = game_player.run(door_game(opens_with: number), frames: 40).screen

      assert_equal Color.resolve(:white), screen.pixel(28, 20), "held at the door, asked for #{number}"
      assert_equal Color.resolve(:red), screen.pixel(36, 20), "the door"
    end
  end

  # A cell of a status bar, and a block of the field's cells, each by worked-out numbers.
  def test_a_status_bar_and_a_block_of_cells
    program = compiled_game("NUMBERBAR") do
      screen :tiled
      TestSetTileNumberKeys.draw_tiles(self, [10, 11, 12])
      field = background :field, tiles: :set, map: Array.new(32) { [12] * 32 }
      bar = status_bar :bar, tiles: :set, map: [[12] * 32] * 2, top: screen_height - 16
      asked = table :asked, [10, 11, 1]
      at = 0
      game_loop do
        if at < 3
          bar.set_tile at, 0, asked[at]
          field.fill_tiles at * 2, 0, 2, 2, asked[at]
          at += 1
        end
      end
    end
    screen = game_player.run(program, frames: 6).screen

    assert_equal %i[red green blue], colors_of_row(screen, (VBlank::Console.for(game_console).description.screen_height / 8) - 2, 3)
    [0, 1].each { |row| assert_equal %i[red red green green blue blue], colors_of_row(screen, row, 6), "row #{row}" }
    assert_backends_agree(program, frames: 6, name: "NUMBERBAR")
  end

  # A background of several rooms takes the number in the room showing.
  def test_a_background_of_several_maps
    program = compiled_game("NUMBERROOMS") do
      screen :tiled
      TestSetTileNumberKeys.draw_tiles(self, [10, 11, 12])
      rooms = background :rooms, tiles: :set, map: { hall: Array.new(20) { [12] * 32 }, cave: Array.new(20) { [10] * 32 } }
      asked = table :asked, [10, 11, 12, 0]
      pass = 0
      game_loop do
        pass += 1
        rooms.show_map :cave if pass == 2
        rooms.set_tile pass - 4, 0, asked[pass - 4] if pass >= 4 && pass < 8
      end
    end
    screen = game_player.run(program, frames: 10).screen

    assert_equal %i[red green blue red], colors_of_row(screen, 0, 4)
    assert_backends_agree(program, frames: 10, name: "NUMBERROOMS")
  end

  # Each area of a background that walks between areas has keys of its own, so there a key is
  # written in the program, and a number worked out is refused, numbers for keys or not.
  private def walking_game(worked_out:)
    compiled_game("NUMBERAREAS") do
      screen :tiled
      TestSetTileNumberKeys.draw_tiles(self, [10, 11], name: :house)
      TestSetTileNumberKeys.draw_tiles(self, [12, 13, 11], name: :cave)
      ground = background :ground, tiles: { house: :house, cave: :cave },
                                   map: { house: { hall: Array.new(20) { [10] * 32 } }, cave: { pit: Array.new(20) { [12] * 32 } } }
      pass = 0
      game_loop do
        pass += 1
        ground.show_map :pit if pass == 5
        ground.set_tile 1, 0, worked_out ? 10 + pass : 11
      end
    end
  end

  def test_a_background_walking_between_areas_takes_a_written_key_of_the_area_showing
    program = walking_game(worked_out: false)

    assert_equal %i[red green red], colors_of_row(game_player.run(program, frames: 3).screen, 0, 3)
    assert_equal %i[red blue red], colors_of_row(game_player.run(program, frames: 10).screen, 0, 3)
  end

  def test_a_background_walking_between_areas_refuses_a_worked_out_number
    error = assert_raises(ArgumentError) { walking_game(worked_out: true) }

    assert_match(/walks between areas/, error.message)
  end

  # Tiles the game paints are keyed 1 to how many there are.
  def test_painted_tiles
    program = compiled_game("NUMBERPAINTED") do
      screen :tiled
      pixels = Array.new(96, width: :byte) { |at| ((at / 32) + 1) * 0x11 }
      box = tiles :box, from: pixels, count: 3, colors: [:transparent, :red, :green, :blue]
      field = background :field, tiles: :box, map: Array.new(20) { [3] * 32 }
      asked = table :asked, [1, 2, 3, 0]
      at = 0
      game_loop do
        if at < 4
          field.set_tile at, 0, asked[at]
          box.changed
          at += 1
        end
      end
    end

    assert_equal %i[red green blue blue], colors_of_row(game_player.run(program, frames: 7).screen, 0, 4)
  end

  # --- keys at the ends of the game's numbers ---

  # A key past what a number of the game can hold is named in the program alone.
  def test_a_key_too_big_to_be_worked_out_is_still_named_in_the_program
    past = 2_147_483_648
    program = field_game([past, 0, 1], [0, 1, 2, -2_147_483_648])
    shown = colors_of_row(game_player.run(program, frames: 7).screen, WORKED_OUT, 4)

    assert_equal %i[green blue blue blue], shown
    assert_backends_agree(program, frames: 7, name: "NUMBERPAST")
    written = compiled_game("WRITTENPAST") do
      screen :tiled
      TestSetTileNumberKeys.draw_tiles(self, [past, 0])
      field = background :field, tiles: :set, map: Array.new(20) { [0] * 32 }
      game_loop { field.set_tile 0, 0, past }
    end

    assert_equal %i[red green], colors_of_row(game_player.run(written, frames: 3).screen, 0, 2)
  end

  def test_keys_that_are_all_too_big_leave_the_cell
    assert_numbers_show({ 0 => :blue, 1 => :blue, -2_147_483_648 => :blue },
                        [2_147_483_648, 2_147_483_649, 2_147_483_650])
  end

  def test_the_smallest_number_a_game_holds_is_a_key
    assert_numbers_show({ -2_147_483_648 => :red, 0 => :green, 2_147_483_647 => :green }, [-2_147_483_648, 0])
  end

  # A background whose walls follow its tiles writes each tile under tests of the number.
  def test_the_biggest_number_a_game_holds_is_a_key_where_walls_follow_tiles
    biggest = 2_147_483_647
    program = compiled_game("NUMBERBIGWALL") do
      screen :tiled
      TestSetTileNumberKeys.draw_tiles(self, [biggest, 0], solid: [biggest])
      image(:hero, "#" => :white) { Minitest::Test::SOLID_TILE }
      field = background :field, tiles: :set, map: Array.new(20) { [0] * 32 }
      sprite(:hero, at: [80, 80]).blocked_by(field)
      asked = table :asked, [biggest, 1], width: :word
      at = 0
      game_loop do
        if at < 2
          field.set_tile at, 0, asked[at]
          at += 1
        end
      end
    end

    assert_equal %i[red green], colors_of_row(game_player.run(program, frames: 5).screen, 0, 2)
    assert_backends_agree(program, frames: 5, name: "NUMBERBIGWALL")
  end

  # --- tilesets that keep the place ---

  private def places_shown(keys, numbers)
    colors_of_row(game_player.run(field_game(keys, numbers), frames: numbers.length + 3).screen, WORKED_OUT, numbers.length)
  end

  def test_characters_are_counted_by_place
    assert_equal %i[red green blue blue], places_shown(%w[a b c], [0, 1, 2, 3])
  end

  def test_characters_and_numbers_together_are_counted_by_place
    assert_equal %i[red green blue blue], places_shown([10, "b", 12], [0, 1, 2, 10])
  end

  # Whether a cell given the worked-out +number+ shows the tile a cell given +key+, written in the
  # program, does. The tiles come from a sheet, whole or by +keys+, over a map of its tile +start+.
  private def sheet_cell_shows?(key, number, start:, keys: {})
    program = compiled_game("NUMBERSHEET") do
      screen :tiled
      tiles :world, { from: SHEET, tile: 8 }.merge(keys)
      room = background :room, tiles: :world, map: Array.new(20) { [start] * 32 }
      asked = table :asked, [number, number]
      at = 0
      room.set_tile 1, 0, key
      game_loop do
        room.set_tile 0, 0, asked[at]
        at = 1
      end
    end
    screen = game_player.run(program, frames: 4).screen
    64.times.all? { |at| screen.pixel(at % 8, at / 8) == screen.pixel(8 + (at % 8), at / 8) }
  end

  def test_a_sheet_imported_whole_is_named_by_its_numbers
    assert sheet_cell_shows?(2, 2, start: 1), "the sheet's second tile is numbered 2"
    assert sheet_cell_shows?(1, 1, start: 2), "the sheet's first tile is numbered 1"
  end

  def test_a_sheet_given_number_keys_is_named_by_key
    assert sheet_cell_shows?(11, 11, start: 10, keys: { 10 => 0, 11 => 1 })
  end
end
