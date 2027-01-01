# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "all/vblank/console/answer_cases"
require "pack_cells_in_front_tests"
require "pack_first_color_solid_tests"

# The verbs of the reference's backgrounds page (.claude/dsl/backgrounds.md) and the parts of them
# that a console answers on its own, one case each (AnswerCases says what a case is held to). The
# `background` verb itself has no case yet.
class TestBackgroundAnswers < Minitest::Test
  include AnswerCases
  include PackCellsInFrontGames
  include PackFirstColorSolidGames

  # The pixels of the eight by eight cell at the top left that are place 0 of its tile, and one
  # that is not.
  CELL_ZEROES = (0...64).select { |at| PackBackgroundGames::COLOR_VIDEO.fetch(1).fetch(at).zero? }.freeze
  CELL_OTHER = (0...64).find { |at| !PackBackgroundGames::COLOR_VIDEO.fetch(1).fetch(at).zero? }
  # What each build says of cells in front on a background that shows its first colour, where the
  # console draws cells in front, and of cells in front where it draws none.
  IN_FRONT_OF_SOLID = { gba: "in front of the sprites", dos: "in front of the sprites",
                        snes: "`first_color_solid: true` and `cells_in_front: true`",
                        genesis: "`first_color_solid: true` and `cells_in_front: true`",
                        ps1: "`first_color_solid: true` and `cells_in_front: true`" }.freeze
  VBlank::Testing::InRactors.share_constants(self)

  def test_a_background_with_several_lists_the_game_changes
    assert_answer :background, limit: :changing_background_lists,
                              says: { gbc: "lists of colors that the game changes", snes: "lists of colors that the game changes",
                                      dos: "several lists of colours the game changes" },
                              shows: { [4, 4] => :red, [12, 4] => :green }, without: unchanged_lists do
      screen :tiled, backdrop: :black
      colors :sea, %i[transparent blue]
      colors :sand, %i[transparent yellow]
      colors :night, %i[transparent red]
      colors :dusk, %i[transparent green]
      image :wave, width: 8, height: 8, colors: :sea, places: Array.new(64, 1)
      image :dune, width: 8, height: 8, colors: :sand, places: Array.new(64, 1)
      tiles :land, "~" => :wave, "." => :dune
      shore = background :shore, tiles: :land, map: ["~."]
      shore.draw_with({ sea: :sea, sand: :sand })
      game_loop do
        recolor :sea, :night
        recolor :sand, :dusk
      end
    end
  end

  # A picture the game draws on as it runs, filled with red on the first pass.
  def test_canvas
    assert_answer :canvas, shows: { [4, 4] => :red }, without: blue_screen, stops: { ps1: "paints a picture from a list" } do
      screen :tiled, backdrop: :blue
      board = canvas :board, width: 16, height: 8, colors: %i[transparent white red]
      background :front, tiles: :board, map: board.cells
      game_loop do
        board.clear :red
      end
    end
  end

  private def blue_screen
    proc do
      screen :tiled, backdrop: :blue
      image :clear, width: 8, height: 8, data: Array.new(64, :transparent)
      tiles :ground, "#" => :clear
      background :front, tiles: :ground, map: ["##"]
      game_loop {}
    end
  end

  # The tile goes to its second picture, which is green.
  def test_tile_pictures
    assert_answer :tile_pictures, shows: { [4, 4] => :green }, without: first_picture,
                                  stops: { ps1: "paints a picture from a list" } do
      screen :tiled, backdrop: :blue
      colors :pond, %i[transparent red green]
      image :red_tile, width: 8, height: 8, colors: :pond, places: Array.new(64, 1)
      image :green_tile, width: 8, height: 8, colors: :pond, places: Array.new(64, 2)
      water = tile_pictures :water, colors: :pond, tiles: { left: %i[red_tile green_tile] }
      tiles :field, "l" => water[:left]
      background :ground, tiles: :field, map: ["ll"]
      game_loop do
        water.show 1
      end
    end
  end

  private def first_picture
    proc do
      screen :tiled, backdrop: :blue
      colors :pond, %i[transparent red green]
      image :red_tile, width: 8, height: 8, colors: :pond, places: Array.new(64, 1)
      tiles :field, "l" => :red_tile
      background :ground, tiles: :field, map: ["ll"]
      game_loop {}
    end
  end

  # A tile the game paints, shown when the game says it has changed.
  def test_a_tile_the_game_paints
    assert_answer :tiles, limit: :painted_array, shows: { [4, 4] => :red }, without: unpainted_tile,
                          says: { ps1: "paints a picture from a list" } do
      screen :tiled, backdrop: :blue
      colors :ink, %i[transparent white red]
      pixels = Array.new(32, 0, width: :byte)
      tag = tiles :tag, from: pixels, count: 1, colors: :ink
      background :front, tiles: :tag, map: [[1]]
      game_loop do
        pixels.length.times { |at| pixels[at] = 0x22 }
        tag.changed
      end
    end
  end

  private def unpainted_tile
    proc do
      screen :tiled, backdrop: :blue
      image :clear, width: 8, height: 8, data: Array.new(64, :transparent)
      tiles :ground, "#" => :clear
      background :front, tiles: :ground, map: ["#"]
      game_loop {}
    end
  end

  # A row of two cells changed at once, from red tiles to green.
  def test_a_block_of_cells_set_at_once
    assert_answer :background, limit: :cell_block, shows: { [4, 4] => :red, [12, 4] => :green }, without: two_tiles(filled: false),
                              says: { dos: "a block of tiles set at once" }, &two_tiles(filled: true)
  end

  private def two_tiles(filled:)
    proc do
      screen :tiled, backdrop: :blue
      image :red_tile, width: 8, height: 8, data: Array.new(64, :red)
      image :green_tile, width: 8, height: 8, data: Array.new(64, :green)
      tiles :ground, "r" => :red_tile, "g" => :green_tile
      field = background :field, tiles: :ground, map: ["rrrr", "rrrr"]
      game_loop do
        field.fill_tiles 1, 0, 2, 1, "g" if filled
      end
    end
  end

  # A bar of red across the top.
  def test_status_bar
    assert_answer :status_bar, shows: { [4, 4] => :red }, without: blue_screen, stops: { genesis: "part of the status bar" } do
      screen :tiled, backdrop: :blue
      image :stripe, width: 8, height: 8, data: Array.new(64, :red)
      tiles :ground, "#" => :stripe
      status_bar :hud, tiles: :ground, map: ["####"], top: 0
      game_loop {}
    end
  end

  # The same two lists, the game never changing them.
  private def unchanged_lists
    proc do
      screen :tiled, backdrop: :black
      colors :sea, %i[transparent blue]
      colors :sand, %i[transparent yellow]
      image :wave, width: 8, height: 8, colors: :sea, places: Array.new(64, 1)
      image :dune, width: 8, height: 8, colors: :sand, places: Array.new(64, 1)
      tiles :land, "~" => :wave, "." => :dune
      background :shore, tiles: :land, map: ["~."]
      game_loop {}
    end
  end

  # The game goes from the town to the castle, whose tiles are others, drawn from the same two
  # lists.
  def test_a_background_that_walks_between_areas_with_such_lists
    assert_answer :background, limit: :walking_background_lists,
                              says: { gba: "walks between areas", gbc: "lists of colors that the game changes",
                                      snes: "lists of colors that the game changes", dos: "several lists of colours the game changes" },
                              shows: { [4, 4] => :green, [12, 4] => :red }, without: unchanged_areas do
      screen :tiled, backdrop: :black
      colors :sea, %i[transparent blue]
      colors :sand, %i[transparent yellow]
      colors :night, %i[transparent red]
      colors :dusk, %i[transparent green]
      image :wave, width: 8, height: 8, colors: :sea, places: Array.new(64, 1)
      image :dune, width: 8, height: 8, colors: :sand, places: Array.new(64, 1)
      image :brick, width: 8, height: 8, colors: :sand, places: Array.new(64, 1)
      image :stone, width: 8, height: 8, colors: :sea, places: Array.new(64, 1)
      tiles :town, "~" => :wave, "." => :dune
      tiles :castle, "~" => :brick, "." => :stone
      world = background :world, tiles: { town: :town, castle: :castle }, map: { town: ["~."], castle: ["~."] }
      world.draw_with({ sea: :sea, sand: :sand })
      pass = 0
      game_loop do
        pass += 1
        recolor :sea, :night
        recolor :sand, :dusk
        world.show_map 1 if pass == 2
      end
    end
  end

  private def unchanged_areas
    proc do
      screen :tiled, backdrop: :black
      colors :sea, %i[transparent blue]
      colors :sand, %i[transparent yellow]
      image :brick, width: 8, height: 8, colors: :sand, places: Array.new(64, 1)
      image :stone, width: 8, height: 8, colors: :sea, places: Array.new(64, 1)
      tiles :castle, "~" => :brick, "." => :stone
      background :world, tiles: :castle, map: ["~."]
      game_loop {}
    end
  end

  # Place 0 of the background's only tile shows the list's first colour.
  def test_a_background_that_shows_its_first_colour
    assert_answer :background, limit: :solid_first_color, shows: { [4, 4] => :red }, without: see_through_water do
      screen :tiled, backdrop: :blue
      colors :sea, %i[red white]
      image :water, width: 8, height: 8, colors: :sea, places: Array.new(64, 0), first_color_solid: true
      tiles :ground, "~" => :water
      background :field, tiles: :ground, map: ["~~~~"]
      game_loop {}
    end
  end

  private def see_through_water
    proc do
      screen :tiled, backdrop: :blue
      colors :sea, %i[red white]
      image :water, width: 8, height: 8, colors: :sea, places: Array.new(64, 0)
      tiles :ground, "~" => :water
      background :field, tiles: :ground, map: ["~~~~"]
      game_loop {}
    end
  end

  # A sprite behind the background shows where the tile is at place 0 and is hidden where it is at
  # place 1.
  def test_a_sprite_behind_a_background_that_shows_its_first_colour
    assert_answer :background, limit: :solid_first_color_behind_sprite,
                              says: { snes: "behind a background that shows its first colour",
                                      ps1: "behind a background that shows its first colour",
                                      dos: "behind a background that shows its first colour",
                                      genesis: "a sprite behind a background" },
                              shows: { [1, 1] => :red, [5, 1] => :white, [17, 1] => :green, [21, 1] => :white },
                              without: without_behind_solid, &behind_water(marked: true)
  end

  # The game without what the console's answer is about: on the Advance the same game with nothing
  # solid; on the Genesis, which refuses any sprite behind a background, with the sprite in front;
  # elsewhere with no sprite, since the fault there is the sprite not showing.
  private def without_behind_solid
    case game_console
    when :gba then behind_water(solid: false, marked: true)
    when :genesis then behind_water(marked: true, behind: false)
    else behind_water(marked: false)
    end
  end

  # Water with place 0 in its left half and place 1 in its right, and with +marked+ a sprite in the
  # third cell, +behind+ the water or in front of it.
  private def behind_water(marked:, solid: true, behind: true)
    proc do
      screen :tiled, backdrop: :blue
      colors :sea, %i[red white]
      halves = Array.new(8, ([0] * 4) + ([1] * 4)).flatten
      image :water, width: 8, height: 8, colors: :sea, places: halves, **(solid ? { first_color_solid: true } : {})
      image :mark, width: 8, height: 8, data: Array.new(64, :green)
      tiles :ground, "~" => :water
      order = behind ? %i[sprites water] : %i[water sprites]
      layers(*order)
      layer(:sprites) { sprite(:marker, at: [16, 0], image: :mark) } if marked
      layer(:water) { background :field, tiles: :ground, map: ["~~~~"] }
      game_loop {}
    end
  end

  def test_recolor_of_a_background_that_shows_its_first_colour
    assert_answer :background, limit: :solid_first_color_recolored,
                              says: { snes: "the colours of a background that shows its first colour",
                                      genesis: "the colours of a background that shows its first colour" },
                              shows: { [4, 4] => :yellow },
                              without: game_console == :gba ? gold_water(solid: false, recolored: true) : gold_water(recolored: false),
                              &gold_water(recolored: true)
  end

  private def gold_water(recolored:, solid: true)
    proc do
      screen :tiled, backdrop: :blue
      colors :sea, %i[red white]
      colors :gold, %i[yellow black]
      image :water, width: 8, height: 8, colors: :sea, places: Array.new(64, 0), **(solid ? { first_color_solid: true } : {})
      tiles :ground, "~" => :water
      field = background :field, tiles: :ground, map: ["~~~~"]
      field.draw_with :sea if recolored
      game_loop { recolor :sea, :gold if recolored }
    end
  end

  # A sprite under a cell marked in front shows at place 0 of the cell, in the game from a data
  # pack. The Advance and DOS builds draw no cell in front, so their answer is that wall's.
  def test_a_sprite_under_cells_in_front_of_a_background_that_shows_its_first_colour
    zeroes = CELL_ZEROES.map { |at| [[at % 8, at / 8], :green] }.to_h
    other = { [CELL_OTHER % 8, CELL_OTHER / 8] => SOLID_PALETTE.fetch(PackBackgroundGames::COLOR_VIDEO.fetch(1).fetch(CELL_OTHER)) }
    Dir.mktmpdir do |folder|
      from = color_original(folder, SOLID_SCREEN)
      with = -> { solid_game(from, SOLID_SCREEN, cells_in_front: true) }
      # A console that draws no cell in front is held to what the sprite shows over the cells.
      none = lambda do
        solid_game(from, SOLID_SCREEN, solid: game_console != :gba, sprite_on_top: %i[gba dos].include?(game_console))
      end
      assert_answer :background, limit: :solid_first_color_in_front, shows: zeroes.merge(other), program: with, without: none,
                                says: IN_FRONT_OF_SOLID
    end
  end

  # Tiles that take turns show their bank's first colour at place 0, picture after picture. The
  # first cell's tile shows picture 0 of its turn after five passes, which is all place 0. A frame
  # later where the console shows a picture a frame behind.
  def test_tiles_taking_turns_on_a_background_that_shows_its_first_colour
    picture = PackBackgroundGames::COLOR_VIDEO.fetch(BELT.fetch(1).fetch(0))
    shows = (0...64).map { |at| [[at % 8, at / 8], SOLID_PALETTE.fetch(picture.fetch(at))] }.to_h
    Dir.mktmpdir do |folder|
      from = color_original(folder, SOLID_SCREEN)
      with = -> { solid_game(from, SOLID_SCREEN, turning: true) }
      # The PlayStation makes no tiles that take turns, so its game without the part keeps them
      # still.
      none = -> { solid_game(from, SOLID_SCREEN, solid: game_console == :ps1, turning: game_console != :ps1) }
      # The PlayStation refuses `tile_pictures` whole, which has its own case.
      assert_answer :background, limit: :solid_first_color_turning_tiles, beside: :tile_pictures, shows: shows,
                                frames: 5 + framework_drawing_lag, program: with, without: none,
                                says: { dos: "on a background that shows its first colour",
                                        ps1: "paints a picture from a list" }
    end
  end

  def test_cells_in_front_of_the_sprites
    Dir.mktmpdir do |folder|
      with = -> { front_game(folder) }
      none = -> { front_game(folder, cells_in_front: false) }
      assert_answer :background, limit: :cells_in_front, shows: wanted_pixels, frames: 3, program: with, without: none
    end
  end

  # Twice the size about the top left corner, red where the tile as drawn is white, and white
  # where it is red.
  def test_a_background_that_turns_or_resizes
    assert_answer :background, limit: :turning_background,
                              says: { gbc: "it cannot turn or resize a background", snes: "does not use the layer that can turn",
                                      genesis: "it cannot turn or resize a background",
                                      ps1: "does not turn or resize a background" },
                              stops: { gbc: "no writer here for :affine_background",
                                       snes: "no writer here for :affine_background",
                                       genesis: "no writer here for :affine_background",
                                       ps1: "part of sprites and tiled backgrounds" },
                              shows: { [5, 1] => :red, [9, 1] => :white }, without: striped(resized: false),
                              &striped(resized: true)
  end

  private def striped(resized:)
    proc do
      screen :tiled, backdrop: :blue
      halves = Array.new(8, ([:red] * 4) + ([:white] * 4)).flatten
      image :stripes, width: 8, height: 8, data: halves
      tiles :ground, "#" => :stripes
      field = background :field, tiles: :ground, map: ["####", "####"]
      game_loop { field.turns_around(0, 0, map_point: [0, 0]).scale(2.0) if resized }
    end
  end

  # A sprite behind a background shows through its see-through places and is hidden by the rest.
  def test_a_sprite_behind_a_background
    assert_answer :background, limit: :sprite_behind, says: "a sprite behind a background",
                              shows: { [17, 1] => :green, [21, 1] => :white }, without: fenced(behind: false),
                              &fenced(behind: true)
  end

  private def fenced(behind:)
    proc do
      screen :tiled, backdrop: :blue
      halves = Array.new(8, ([:transparent] * 4) + ([:white] * 4)).flatten
      image :fence, width: 8, height: 8, data: halves
      image :mark, width: 8, height: 8, data: Array.new(64, :green)
      tiles :rails, "#" => :fence
      order = behind ? %i[sprites rails] : %i[rails sprites]
      layers(*order)
      layer(:sprites) { sprite :marker, at: [16, 0], image: :mark }
      layer(:rails) { background :field, tiles: :rails, map: ["####"] }
      game_loop {}
    end
  end
end
