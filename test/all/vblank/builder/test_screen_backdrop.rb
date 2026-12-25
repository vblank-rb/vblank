# frozen_string_literal: true

require "test_helper"
require "screen_backdrop_games"

# The colour a screen shows wherever nothing is drawn — the backdrop: the cells a background leaves
# empty, the see-through pixels of its tiles, a scene with no background, and the frames before a
# screen's background is up. Black unless the game says another. A scene that says one of its own
# is in test/console/gba/: the Color keeps one for the game.
class TestScreenBackdrop < Minitest::Test
  include VBlank::Testing::Pictures

  RED = VBlank::Graphics::Color.rgb(31, 0, 0)
  WHITE = VBlank::Graphics::Color.rgb(31, 31, 31)

  # A tiled game whose screen says +backdrop+ (nil for nothing), showing the corner tile from frame
  # +up_at+ on.
  private def corner_game(backdrop:, up_at: 0)
    b = Builder.new
    b.instance_eval do
      backdrop ? screen(:tiled, backdrop: backdrop) : screen(:tiled)
      ScreenBackdropGames.declare_corner_tile(self)
      state = -1
      tick = 0
      scene(:corner) { background :field, tiles: :corner_set, map: ["c"] }
      game_loop do
        state = 0 if tick == up_at
        tick += 1
        call({ 0 => :corner }, number: state)
      end
    end
    b.finalize_program
    b.program
  end

  def test_nothing_drawn_is_black_unless_the_game_says
    screen = game_player.run(corner_game(backdrop: nil), frames: 4).screen

    assert_equal 0, screen.pixel(100, 100), "an empty cell"
    assert_equal 0, screen.pixel(1, 1), "a see-through pixel"
    assert_equal RED, screen.pixel(6, 1)
  end

  def test_a_screen_says_the_colour_nothing_drawn_shows
    screen = game_player.run(corner_game(backdrop: :white), frames: 4).screen

    assert_equal WHITE, screen.pixel(100, 100), "an empty cell"
    assert_equal WHITE, screen.pixel(1, 1), "a see-through pixel"
    assert_equal RED, screen.pixel(6, 1), "a drawn pixel is as drawn"
  end

  # Before any background is up, the whole screen is nothing drawn.
  def test_the_frames_before_a_background_is_up_show_the_backdrop
    screen = game_player.run(corner_game(backdrop: :white, up_at: 6), frames: 3).screen

    assert_equal WHITE, screen.pixel(6, 1)
    assert_equal WHITE, screen.pixel(100, 100)
  end

  # A scene's own `screen` of the game's kind changes nothing about the display, so its scene shows
  # as it would without it.
  def test_a_scenes_own_screen_of_the_games_kind_shows_its_scene
    assert_backends_agree(ScreenBackdropGames.title_and_board(title_screen: {}), frames: [3, 12], name: "SAMEKIND")
  end

  # ...AND one that says the game's own backdrop again shows it, on the Color too.
  def test_a_scene_saying_the_games_backdrop_again_shows_it
    screen = game_player.run(ScreenBackdropGames.title_and_board(title_screen: { backdrop: :black }), frames: 3).screen

    assert_equal 0, screen.pixel(100, 100)
  end

  # A game with no background at all shows nothing but its backdrop.
  def test_a_game_with_no_background_shows_its_backdrop
    b = Builder.new
    b.instance_eval do
      screen :tiled, backdrop: :white
      tick = 0
      game_loop { tick += 1 }
    end
    b.finalize_program

    assert_equal WHITE, game_player.run(b.program, frames: 3).screen.pixel(100, 100)
    assert_backends_agree(b.program, frames: 3, name: "NOBG")
  end

  # The console shows it too, pixel for pixel: before the background is up, and after.
  def test_the_console_shows_the_backdrop_as_the_interpreter_does
    assert_backends_agree(corner_game(backdrop: :white, up_at: 3), frames: [2, 6], name: "BACKDROP")
  end

  # A tile that draws the backdrop's own colour, beside one that draws its two others. The Color
  # keeps the backdrop at a place of a tile's colours that lets a sprite behind show through, so a
  # pixel the tile draws in that colour needs a place of its own.
  private def drawn_in_the_backdrops_color_game(backdrop:, drawn:)
    VBlank.game("DRAWNBACK", consoles: [game_console]) do
      backdrop ? screen(:tiled, backdrop: backdrop) : screen(:tiled)
      image(:two, "r" => :red, "g" => :green) { (["rrrrgggg"] * 8).join("\n") }
      image(:three, "k" => drawn, "r" => :red, "g" => :green) { (["rrrggkkk"] * 8).join("\n") }
      tiles :set, "2" => :two, "3" => :three
      background :field, tiles: :set, map: ["23"]
      game_loop {}
    end.program(console: game_console)
  end

  def test_a_tile_draws_the_backdrops_own_color_beside_a_tile_of_its_others
    [[nil, :black], %i[white white]].each do |backdrop, drawn|
      screen = game_player.run(drawn_in_the_backdrops_color_game(backdrop: backdrop, drawn: drawn), frames: 3).screen

      assert_equal RED, screen.pixel(8, 1)
      assert_equal VBlank::Graphics::Color.resolve(drawn), screen.pixel(14, 1), "drawn in #{drawn}"
    end
  end

  # A painted screen draws every pixel, so there is nowhere a backdrop shows.
  def test_a_painted_screen_cannot_say_a_backdrop
    b = Builder.new
    error = assert_raises(ArgumentError) { b.instance_eval { screen :bitmap, backdrop: :white } }

    assert_match(/clear_screen/, error.message)
  end
end
