# frozen_string_literal: true

require "test_helper"
require "compiled_game"

# The refusal of a game by the console's build, in words naming what it lacks and the console.
module FirstColorSolidRefusals
  private def assert_cartridge_refused(game, phrase)
    built = game.copy.tap { |program| program.console = game_console }
    error = assert_raises(VBlank::IR::Backends::NotMadeYet) do
      VBlank::Console.for(game_console).builder.cartridge_for(built, title: "REFUSED")
    end

    assert_includes error.message, phrase
    assert_includes error.message, VBlank::Console.described(game_console).title
  end
end

# `image ..., first_color_solid: true` on a console whose own palettes show colour 0 see-through:
# the build draws the list's first colour at place 0 all the same, through pictures of two lists,
# a scrolled background, another background behind, and a cell the game writes. Each game is held
# to the interpreter by the run, and read at pixels of place 0 and of another place.
module FirstColorSolidDrawnTests
  include CompiledGame

  # Place 0 in the left half of the picture and place 1 in the right.
  HALVES = (([0] * 4) + ([1] * 4)).then { |row| row * 8 }.freeze
  VBlank::Testing::InRactors.share_constants(self)

  private def colours_at(program, points, frames: 6)
    screen = game_player.run(program, frames: frames).screen
    points.map { |x, y| screen.pixel(x, y) }
  end

  private def named(*colours) = colours.map { |colour| VBlank::Graphics::Color.resolve(colour) }

  def test_pictures_of_two_lists_each_show_their_own_first_colour
    program = compiled_game("Two lists") do
      screen :tiled, backdrop: :blue
      colors :sea, %i[red white]
      colors :dune, %i[yellow white]
      image :water, width: 8, height: 8, colors: :sea, places: HALVES, first_color_solid: true
      image :sand, width: 8, height: 8, colors: :dune, places: HALVES, first_color_solid: true
      tiles :ground, "~" => :water, "." => :sand
      background :field, tiles: :ground, map: Array.new(8, "~.~.~.~.")
      game_loop {}
    end

    assert_equal named(:red, :white, :yellow, :white), colours_at(program, [[1, 1], [5, 1], [9, 1], [13, 1]])
  end

  def test_a_scrolled_background_shows_its_first_colours
    program = compiled_game("Scrolled") do
      screen :tiled, backdrop: :blue
      colors :sea, %i[red white]
      image :water, width: 8, height: 8, colors: :sea, places: HALVES, first_color_solid: true
      tiles :ground, "~" => :water
      field = background :field, tiles: :ground, map: Array.new(32, "~" * 32)
      x = 0
      game_loop do
        x += 3 if x < 12
        field.scroll_to x, x
      end
    end

    assert_equal named(:white, :red), colours_at(program, [[0, 1], [4, 1]], frames: 8)
  end

  def test_it_covers_a_background_behind_it
    program = compiled_game("Over another") do
      screen :tiled, backdrop: :blue
      colors :sea, %i[red white]
      image :water, width: 8, height: 8, colors: :sea, places: HALVES, first_color_solid: true
      image :grass, width: 8, height: 8, data: Array.new(64, :green)
      tiles :ground, "~" => :water
      tiles :lawn, "g" => :grass
      layers :back, :front
      layer(:back) { background :sky, tiles: :lawn, map: Array.new(8, "gggg") }
      layer(:front) { background :field, tiles: :ground, map: Array.new(8, "~~~~") }
      game_loop {}
    end

    assert_equal named(:red, :white), colours_at(program, [[1, 1], [5, 1]])
  end

  def test_a_cell_the_game_writes_with_it_shows_its_first_colour
    program = compiled_game("Written") do
      screen :tiled, backdrop: :blue
      colors :sea, %i[red white]
      image :water, width: 8, height: 8, colors: :sea, places: HALVES, first_color_solid: true
      image :grass, width: 8, height: 8, data: Array.new(64, :green)
      tiles :ground, "~" => :water, "g" => :grass
      field = background :field, tiles: :ground, map: Array.new(8, "gggg")
      t = 0
      game_loop do
        t += 1
        field.set_tile 0, 0, "~" if t == 2
      end
    end

    assert_equal named(:red, :white, :green), colours_at(program, [[1, 1], [5, 1], [9, 1]])
  end
end

# A sprite behind such a background shows where the background is at place 0, as the Game Boy
# Color draws it, and a build that hides it there refuses the game.
module FirstColorSolidSpriteBehindRefusedTests
  include CompiledGame
  include FirstColorSolidRefusals

  def test_a_sprite_behind_it_is_refused_naming_the_console
    game = compiled_game("Behind") do
      screen :tiled, backdrop: :blue
      colors :sea, %i[red white]
      image :water, width: 8, height: 8, colors: :sea, places: Array.new(64, 0), first_color_solid: true
      image :mark, width: 8, height: 8, data: Array.new(64, :green)
      tiles :ground, "~" => :water
      layers :behind, :front
      layer(:behind) { sprite :marker, at: [16, 0], image: :mark }
      layer(:front) { background :field, tiles: :ground, map: ["~~~~"] }
      game_loop {}
    end

    assert_cartridge_refused(game, "behind a background that shows its first colour")
  end
end

# A background that shows its first colour, drawn with another list: a build that writes that list
# with colour 0 see-through refuses the game.
module FirstColorSolidRecolorRefusedTests
  include CompiledGame
  include FirstColorSolidRefusals

  def test_changing_its_list_is_refused_naming_the_console
    game = compiled_game("Recoloured") do
      screen :tiled, backdrop: :blue
      colors :sea, %i[red white]
      colors :gold, %i[yellow black]
      image :water, width: 8, height: 8, colors: :sea, places: Array.new(64, 0), first_color_solid: true
      tiles :ground, "~" => :water
      field = background :field, tiles: :ground, map: Array.new(8, "~~~~")
      field.draw_with :sea
      game_loop { recolor :sea, :gold }
    end

    assert_cartridge_refused(game, "changes the colours of a background that shows its first colour")
  end
end
