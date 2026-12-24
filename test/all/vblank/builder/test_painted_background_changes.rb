# frozen_string_literal: true

require "test_helper"

# A painted screen has no layers, and keeps its picture in the memory a tiled screen keeps its
# tiles and maps in. A line that changes a background while one is up leaves the painting alone,
# and the tiled screen that follows shows what the interpreter shows there.
module PaintedBackgroundChangeGames
  STRIPES = Array.new(20) { "o." * 16 }.freeze
  NIGHT = Array.new(20) { "o" * 32 }.freeze
  WIDE = Array.new(20) { "o." * 36 }.freeze
  SAND = %i[transparent yellow].freeze
  DUSK = %i[transparent white].freeze
  BRICK = %i[transparent red].freeze
  SAND_PIXELS = Array.new(64, :yellow).freeze
  # More colours than one group of the console's table holds, so a painting of them uses the
  # places a background's list of colours is sent to.
  REDS = Array.new(32) { |shade| VBlank::Graphics::Color.rgb(shade, 8, 8) }.freeze
  BRICK_PIXELS = Array.new(64, :red).freeze

  # A field drawn from tiles, up as the game starts, and a painted title that runs +change+ on each
  # pass from the second. The field comes up after pass +leaving_on+, where given, and the game
  # halts on pass +halting_on+. +of+ is what the change is given: the field, a status bar over it,
  # a canvas shown over it, or the field and two backgrounds beside it. With +shades+ the painting
  # has the REDS in it too.
  private def title_game(change, halting_on:, leaving_on: 99, tear_free: false, map: STRIPES, held: false,
                         of: :field, tiled: :tiled, from: :title, shades: false)
    VBlank.game("CHANGE", consoles: [game_console]) do
      screen tiled
      colors :sand_colors, SAND
      colors :dusk, DUSK
      image :sand, width: 8, height: 8, data: SAND_PIXELS, colors: SAND
      image :brick, width: 8, height: 8, data: BRICK_PIXELS, colors: BRICK
      tiles :ground, "." => :sand, "o" => :brick
      field = background :field, tiles: :ground, map: map, held: held
      changed = field
      changed = status_bar(:hud, tiles: :ground, map: ["." * 30] * 2, top: 144) if of == :bar
      if of == :board
        colors :ink, %i[transparent white red]
        changed = canvas :board, width: 64, height: 16, colors: :ink
        background :front, tiles: :board, map: changed.cells
      end
      if of == :all
        two = background :two, tiles: :ground, map: ["o" * 4] * 4
        three = background :three, tiles: :ground, map: ["o" * 2] * 2
        changed = [field, two, three]
      end
      mode = var :mode, 0
      pass = var :pass, 0
      scene :title do
        screen :bitmap, tear_free: tear_free
        # Painted on the first two passes only, both pages of a tear-free screen, so that
        # nothing paints over a write made later.
        if pass < 2
          clear_screen :blue
          fill_rect 100, 100, 8, 8, :green
          REDS.each_with_index { |red, i| fill_rect i * 6, 120, 4, 4, red } if shades
        end
        change.call(changed, pass) if from == :title && pass >= 2
      end
      scene :field do
        screen tiled
      end
      game_loop do
        case mode
        when 0 then call :title
        when 1 then call :field
        end
        change.call(changed, pass) if from == :loop && mode == 0 && pass >= 2
        pass += 1
        mode = 1 if pass == leaving_on
        halt if pass >= halting_on
      end
    end.program(console: game_console)
  end

  # Each change, made where it is asked for: a game's block cannot come from a constant here.
  private def set_tile = ->(field, _pass) { field.set_tile 1, 1, "o" }
  private def set_tile_along = ->(field, pass) { field.set_tile pass, 1, "o" }
  private def fill_tiles = ->(field, _pass) { field.fill_tiles 0, 0, 6, 6, "o" }
  private def show_map = ->(field, _pass) { field.show_map :night }
  private def scroll_by = ->(field, _pass) { field.scroll_by 3, 0 }
  private def show_only_inside = ->(field, _pass) { field.show_only_inside 0, 0, 64, 64 }
  private def hide = ->(field, _pass) { field.hide }
  private def hide_all = ->(all, _pass) { all.each(&:hide) }
  private def draw_with = ->(field, _pass) { field.draw_with({ sand_colors: :dusk }) }
  private def draw_on_board = ->(board, pass) { board.pixel pass, 2, :white }
  private def move_bar = ->(bar, _pass) { bar.move_to 120 }
  private def bar_set_tile = ->(bar, _pass) { bar.set_tile 1, 0, "o" }
  private def turn = ->(field, pass) { field.rotate! pass * 20 }

  private def restore_cells
    lambda do |field, _pass|
      field.fill_tiles 0, 0, 6, 6, "o"
      field.restore_cells 0, 0, 6, 6
    end
  end

  BLUE = VBlank::Graphics::Color.resolve(:blue)
  GREEN = VBlank::Graphics::Color.resolve(:green)

  # The painting is blue with a green square, and no line that changes a background adds to it.
  # Then the field comes up, and shows what the interpreter shows.
  private def assert_painting_left_alone(change, **declared)
    shown = VBlank::Console::DESCRIPTIONS.fetch(game_console)
    painted = declared[:shades] ? [BLUE, GREEN, *REDS] : [BLUE, GREEN]
    [false, true].each do |tear_free|
      title = game_player.run(title_game(change, halting_on: 6, tear_free: tear_free, **declared)).screen
      stray = (0...shown.screen_height).sum { |y| (0...shown.screen_width).count { |x| !painted.include?(title.pixel(x, y)) } }

      assert_equal 0, stray, "pixels in the painting, tear_free: #{tear_free}"
    end
    game_player.run(title_game(change, halting_on: 8, leaving_on: 4, **declared))
  end
end

# The changes only some consoles can make beside a painted screen: the Game Boy Color refuses a
# status bar beside one, a second background, `hide`, `show_only_inside` and a turning screen, holds
# too few colours for a painting of many, and has no memory for a painting beside a big map it
# writes cells of. Played by the files in test/console/gba/ and
# test/console/dos/.
module PaintedBackgroundLayerChangeTests
  include PaintedBackgroundChangeGames

  def test_show_only_inside = assert_painting_left_alone(show_only_inside)
  def test_hide = assert_painting_left_alone(hide)
  def test_draw_with_over_a_painting_of_many_colours = assert_painting_left_alone(draw_with, shades: true)
  def test_hiding_every_background = assert_painting_left_alone(hide_all, of: :all)
  def test_a_canvas_drawn_into = assert_painting_left_alone(draw_on_board, of: :board)
  def test_a_status_bar_moved = assert_painting_left_alone(move_bar, of: :bar)
  def test_a_status_bar_s_set_tile = assert_painting_left_alone(bar_set_tile, of: :bar)
  def test_a_turned_background = assert_painting_left_alone(turn, tiled: :rotozoom, from: :loop)
  def test_set_tile_on_a_big_map = assert_painting_left_alone(set_tile_along, map: WIDE)
end

class TestPaintedBackgroundChanges < Minitest::Test
  include PaintedBackgroundChangeGames

  def test_set_tile = assert_painting_left_alone(set_tile)
  def test_set_tile_at_a_worked_out_cell = assert_painting_left_alone(set_tile_along)
  def test_set_tile_on_a_held_background = assert_painting_left_alone(set_tile_along, held: true)
  def test_fill_tiles = assert_painting_left_alone(fill_tiles)
  def test_restore_cells = assert_painting_left_alone(restore_cells)
  def test_show_map = assert_painting_left_alone(show_map, map: { day: STRIPES, night: NIGHT })
  def test_scroll = assert_painting_left_alone(scroll_by)
  def test_scroll_of_a_big_map = assert_painting_left_alone(scroll_by, map: WIDE)
  def test_draw_with = assert_painting_left_alone(draw_with)
  def test_set_tile_from_the_game_loop = assert_painting_left_alone(set_tile, from: :loop)

  # A background painted onto a screen has no layer for a scroll to move.
  def test_a_scroll_of_a_background_a_painted_scene_declares_is_refused
    %i[scroll_by scroll_to].each do |verb|
      assert_scroll_refused(verb, in_scene: true)
    end
  end

  def test_a_scroll_of_a_painted_background_in_a_game_with_no_tiled_screen_is_refused
    %i[scroll_by scroll_to].each do |verb|
      assert_scroll_refused(verb, in_scene: false)
    end
  end

  # The sign is every screen's, so it scrolls on the field, and the line leaves the painting alone.
  def test_a_scroll_of_a_painted_background_the_tiled_screen_shows_is_built
    game_player.run(painted_sign_game(:scroll_by, in_scene: false, tiled: true))
  end

  private def assert_scroll_refused(verb, in_scene:)
    error = assert_raises(ArgumentError, VBlank::BuildError) { painted_sign_game(verb, in_scene: in_scene) }

    assert_match(/`screen :bitmap`, so `#{verb}` cannot move it/, error.message)
  end

  private def painted_sign_game(verb, in_scene:, tiled: false)
    VBlank.game("SIGN", consoles: [game_console]) do
      screen :bitmap
      image(:brick, "#" => :red) { (["########"] * 8).join("\n") }
      tiles :ground, "o" => :brick
      sign = nil
      sign = background(:sign, tiles: :ground, map: ["o" * 8] * 8) unless in_scene
      mode = var :mode, 0
      scene(:title) do
        screen :bitmap
        sign = background(:sign, tiles: :ground, map: ["o" * 8] * 8) if in_scene
        verb == :scroll_by ? sign.scroll_by(1, 0) : sign.scroll_to(1, 0)
      end
      scene(:field) do
        screen(tiled ? :tiled : :bitmap)
      end
      game_loop do
        case mode
        when 0 then call :title
        when 1 then call :field
        end
      end
    end.program(console: game_console)
  end
end
