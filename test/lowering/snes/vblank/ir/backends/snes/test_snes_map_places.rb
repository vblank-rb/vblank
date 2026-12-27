# frozen_string_literal: true

require "test_helper"

# Where the Super Nintendo build finds a second place for a layer's map (SNES::MapPlaces).
class TestSNESMapPlaces < Minitest::Test
  Places = VBlank::IR::Backends::SNES::MapPlaces
  Grid = Struct.new(:number, :bytes)

  # A grid of +screens+ screens of 32×32 cells.
  def grid(number, screens) = Grid.new(number, "\0".b * (screens * 2 * Places::SCREEN_WORDS))

  def put(grid, again: false) = Places::Put.new(grid: grid, streamed: false, again: again)

  def big_map = Places::Put.new(grid: nil, streamed: true, again: false)

  def places(puts, background_places: 100, sprite_places: 100, third_layer: false)
    Places.second_places(puts, third_layer: third_layer, background_places: background_places, sprite_places: sprite_places)
  end

  def test_a_layer_whose_map_never_changes_takes_no_room
    one = grid(0, 4)

    assert_empty places({ 0 => [put(one)], 1 => [big_map] })
    assert_empty places({ 0 => [put(one), put(one)] })
  end

  # A map put up again with cells the game set on it differs from the one showing.
  def test_a_map_put_up_again_with_its_cells_changed_takes_a_second_place
    one = grid(0, 4)

    assert_equal [0], places({ 0 => [put(one), put(one, again: true)] }).keys
  end

  # A map of 64×32 cells leaves half its layer's place free, so it takes no tile memory.
  def test_the_second_place_keeps_clear_of_the_tiles_and_the_maps
    at = places({ 0 => [put(grid(0, 2)), put(grid(1, 2))] }, background_places: 1024, sprite_places: 512)

    assert_equal({ 0 => VBlank::IR::Backends::SNES::Runtime::Picture::LAYER_MAPS[0] + (2 * Places::SCREEN_WORDS) }, at)
  end

  # Tiles to the end of their memory and of the sprites' leave the other layer's place, which holds
  # an empty screen of cells and so has 3K words free: room for no map of 64×64 cells.
  def test_a_layer_with_no_room_keeps_one_place
    maps = [put(grid(0, 4)), put(grid(1, 4))]

    assert_empty places({ 0 => maps }, background_places: 1024, sprite_places: 512)
  end

  # The larger map takes the room first, so which layer it is on does not decide whether it fits.
  def test_the_largest_map_takes_the_room_first
    small = [put(grid(0, 1)), put(grid(1, 1))]
    large = [put(grid(2, 4)), put(grid(3, 4))]

    at = places({ 0 => small, 1 => large }, background_places: 768, sprite_places: 512)

    assert_equal [0, 1], at.keys.sort
    assert_equal 768 * Places::TILE_WORDS, at[1]
  end
end
