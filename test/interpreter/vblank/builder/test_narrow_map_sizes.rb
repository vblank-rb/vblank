# frozen_string_literal: true

require "test_helper"
require "pack_background_tests"

# Which maps are given empty cells to cover a screen wider than their field (Builder::Tiled), told
# by the size of the map the build hands the console. What each then shows is in
# test/all/vblank/builder/test_narrow_maps_on_wide_screens.rb.
class TestNarrowMapSizes < Minitest::Test
  include PackBackgroundGames

  MAP = Ractor.make_shareable(Array.new(20, "#" * 30))

  private def map_width(program) = program.walk.find { |node| node.kind == :background }.map.map(&:length).max

  private def built(console, &setup)
    game = VBlank.game("SIZES", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :tiled
      image(:wall, "#" => :gray) { Array.new(8, "########").join("\n") }
      tiles :stone, "#" => :wall
      instance_exec(&setup)
      game_loop {}
    end
    game.program(console: console)
  end

  # Their screens are no wider than the field, so their cartridges hold the map as written, and
  # are byte for byte what they were before maps were ever given empty cells.
  def test_a_screen_no_wider_than_the_field_keeps_the_map_as_written
    %i[gba gbc snes].each do |console|
      program = built(console) do
        strip = background :strip, tiles: :stone, map: MAP
        strip.scroll_to 16, 0
      end

      assert_equal 30, map_width(program), console.to_s
    end
  end

  def test_a_wider_screen_is_given_empty_cells_as_far_as_it_goes
    %i[genesis ps1 dos].each do |console|
      program = built(console) { background :room, tiles: :stone, map: MAP }

      assert_equal 40, map_width(program), console.to_s
    end
  end

  # A turning background wraps at a field of its own.
  def test_a_turning_background_keeps_the_map_as_written
    program = built(:dos) do
      floor = background :floor, tiles: :stone, map: MAP
      floor.scale 2.0
    end

    assert_equal 30, map_width(program)
  end

  # A status bar is fixed, and its own map starts at its own corner.
  def test_a_status_bar_keeps_the_map_as_written
    program = built(:dos) { status_bar :score, tiles: :stone, map: ["#" * 30], top: 192 }

    assert_equal 30, map_width(program)
  end

  # An original's map keeps its size, so that a build reading it as the game starts shows it as the
  # build that holds it does.
  def test_a_map_from_a_data_pack_keeps_its_size
    Dir.mktmpdir do |folder|
      words = [ADVANCE_CELL.(1), ADVANCE_CELL.(2), ADVANCE_CELL.(3), ADVANCE_CELL.(0)]
      from = original(folder, :gba, PLACES.map(&LOW_HALF_FIRST).join, words)
      program = pack_game(from, 4, words, across: 4, cell: 8,
                                          options: VBlank::Cartridge::Options.new(console: VBlank::Console.named(:dos)))

      assert_equal 4, map_width(program)
    end
  end
end
