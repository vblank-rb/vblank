# frozen_string_literal: true

require "test_helper"
require "many_tiles"

# Games whose scenes each have a background with many tiles of their own, for the tests of what the
# PlayStation does when the tiles of all of them are more than its video memory holds
# (test_scene_tiles_on_the_playstation.rb, test_ps1_scene_tiles.rb).
module SceneTileSetGames
  # A map is this many cells each way, the most a plane holds, and its tiles go this many to a row,
  # which is what the screen shows.
  MAP_CELLS = 64
  ACROSS = 40

  # Tiles the background every screen shows takes from the first scene's set, the same pictures.
  SHARED = 8

  module_function

  # A map that shows each of the tiles 0 to +count+ - 1 of a set once.
  def map(count)
    Array.new(MAP_CELLS) do |row|
      Array.new(MAP_CELLS) do |column|
        number = (row * ACROSS) + column
        number if column < ACROSS && number < count
      end
    end
  end

  # A strip of the shared tiles, a row below the screen's top.
  def title_strip = [[nil] * SHARED, (0...SHARED).to_a]

  # Three scenes: :land and :sea, each with a background of +each+ tiles of its own, and :title
  # with none. The game goes :land, :title, :land, :sea and back to :land. A scene changes a cell
  # and scrolls from its first pass. +inside_test+ writes the pick inside an `if` of the loop, and
  # +loads_first+ gives each hand-over a pass of its own. +title_shows_sky+ gives :title a
  # background whose tiles are all ones :sky shows.
  def three_scenes(each:, inside_test: false, loads_first: false, title_shows_sky: false)
    games = self
    b = VBlank::Builder.new
    b.instance_eval do
      screen :tiled
      ManyTiles.declare(self, :land_set, each, :red)
      ManyTiles.declare(self, :sea_set, each, :green, from: each)
      ManyTiles.declare(self, :sky_set, SHARED, :red)
      image(:dot, "#" => :white) { "########\n" * 8 }
      image(:mark, "#" => :yellow, "." => :blue) { "####....\n" * 8 }
      sprite :dot, at: [300, 200]
      background :sky, tiles: :sky_set, map: [(0...SHARED).to_a]
      state = 0
      tick = 0
      scene(:land, loads_first: loads_first) do
        ground = background :ground, tiles: :land_set, map: games.map(each)
        sprite :land_mark, at: [16, 216], image: :mark
        ground.set_tile 39, 29, 3
        ground.set_tile 38, 29, each - 1
        ground.scroll_by 1, 0
      end
      scene(:title, loads_first: loads_first) do
        background :clouds, tiles: :sky_set, map: games.title_strip if title_shows_sky
        sprite :title_mark, at: [120, 120], image: :mark
      end
      scene(:sea, loads_first: loads_first) do
        water = background :water, tiles: :sea_set, map: games.map(each)
        water.set_tile 39, 29, 5
        water.set_tile 37, 29, each - 1
        water.scroll_by 0, 1
      end
      pick = -> { call({ 0 => :land, 1 => :title, 2 => :sea }, number: :state) }
      game_loop do
        tick += 1
        state = 1 if tick == 4
        state = 0 if tick == 6
        state = 2 if tick == 8
        state = 0 if tick == 12
        if inside_test
          pick.call if tick >= 0
        else
          pick.call
        end
      end
    end
    b.finalize_program
    b.program
  end

  # :land and :sea, a background of +each+ tiles each. On the fourth pass the game picks :sea and
  # then :land again, so both take over in one pass.
  def picks_twice(each:)
    games = self
    b = VBlank::Builder.new
    b.instance_eval do
      screen :tiled
      ManyTiles.declare(self, :land_set, each, :red)
      ManyTiles.declare(self, :sea_set, each, :green, from: each)
      scene(:land) { background :ground, tiles: :land_set, map: games.map(each) }
      scene(:sea) { background :water, tiles: :sea_set, map: games.map(each) }
      state = 0
      tick = 0
      pick = -> { call({ 0 => :land, 1 => :sea }, number: :state) }
      game_loop do
        tick += 1
        state = 1 if tick == 4
        pick.call
        state = 0
        pick.call
      end
    end
    b.finalize_program
    b.program
  end

  # :land and :sea, a background of +land+ and +sea+ tiles of their own, over one of +sky+ tiles
  # that every screen shows, with +pictures+ sprite pictures of 128 by 128. The game shows :land,
  # then :sea from the fourth pass and :land again from the sixth. With +variables+ of 2 each is
  # picked by a variable of its own. +note+ picks a scene with no background by another variable,
  # after them.
  def two_scenes(land:, sea:, sky: 0, pictures: 0, variables: 1, note: false)
    games = self
    b = VBlank::Builder.new
    b.instance_eval do
      screen :tiled
      ManyTiles.declare(self, :land_set, land, :red)
      ManyTiles.declare(self, :sea_set, sea, :green, from: land)
      if sky.positive?
        ManyTiles.declare(self, :sky_set, sky, :yellow, from: land + sea)
        background :sky, tiles: :sky_set, map: games.map(sky)
      end
      pictures.times do |number|
        image :"crowd#{number}", width: 128, height: 128, data: games.picture(number)
        sprite :"crowd#{number}", at: [400, 10]
      end
      scene(:land) { background :ground, tiles: :land_set, map: games.map(land) }
      scene(:sea) { background :water, tiles: :sea_set, map: games.map(sea) }
      image(:dot, "#" => :white) { "########\n" * 8 }
      scene(:note) { sprite :dot, at: [8, 8] } if note
      first = 0
      second = 0
      tick = 0
      game_loop do
        tick += 1
        first = 1 if tick == 4
        first = 0 if tick == 6
        if variables == 2
          call({ 0 => :land }, number: :first)
          call({ 0 => :sea }, number: :second)
        else
          call({ 0 => :land, 1 => :sea }, number: :first)
          call({ 0 => :note }, number: :second) if note
        end
      end
    end
    b.finalize_program
    b.program
  end

  # A picture of 128 by 128 in more colours than a table holds, each +number+ its own.
  def picture(number) = Array.new(128 * 128) { |at| 1 + (((at * 7) + (number * 991)) % 32_000) }
end
