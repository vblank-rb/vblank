# frozen_string_literal: true

require "test_helper"
require "differential"

# The maps the games below scroll down, every cell of a column and a row in a color of its own.
module ScrolledDownGames
  CONSOLES = %i[gba gbc snes genesis ps1 dos].freeze
  COLORS = %i[red green blue yellow cyan magenta white orange].freeze

  def self.color_at(col, row) = COLORS[(col + (col / 8) + (row * 3)) % COLORS.length]

  # +across+ cells by +down+, its colors +shift+ columns along.
  def self.map(across, down, shift)
    Array.new(down) { |row| Array.new(across) { |col| COLORS.index(color_at(col + shift, row)).to_s }.join }.freeze
  end

  def self.declare_tiles(game)
    COLORS.each_with_index { |color, i| game.image(:"cell_#{i}", "#" => color) { Array.new(8) { "#" * 8 }.join("\n") } }
    game.tiles :cells, COLORS.each_index.to_h { |i| [i.to_s, :"cell_#{i}"] }
  end
end

# A background scrolled +down+ pixels which then shows its other map, and later scrolls two rows
# back up, so the row above the one the view started on comes into view.
def scrolled_down_show_map_game(across, rows, down)
  first = ScrolledDownGames.map(across, rows, 0)
  second = ScrolledDownGames.map(across, rows, 3)
  VBlank.game "DOWNSHOW", consoles: ScrolledDownGames::CONSOLES do
    screen :tiled
    ScrolledDownGames.declare_tiles(self)
    field = background :field, tiles: :cells, map: { first: first, second: second }
    tick = 0
    game_loop do
      tick += 1
      field.scroll_to 0, down if tick == 3
      field.show_map :second if tick == 6
      field.scroll_to 0, down - 16 if tick == 10
    end
  end
end

# A new map is copied onto the console's grid from the row at the top of the view, on to the last
# row, then round from the first. Every row has to be the new map's, and the copy has to end.
class TestMapScrolledDown < Minitest::Test
  include Differential

  # The view five rows down.
  def test_a_new_map_shows_under_a_view_forty_pixels_down = assert_new_map_shows(32, 20, 40)

  # The view on the second row, so that the copy comes round for one row.
  def test_a_new_map_shows_under_a_view_on_the_second_row = assert_new_map_shows(32, 20, 8)

  def test_a_new_map_shows_under_a_view_on_the_row_before_the_last = assert_new_map_shows(32, 20, 144)

  def test_a_new_map_shows_under_a_view_on_the_last_row = assert_new_map_shows(32, 20, 152)

  # No row of the map is at the top of this view, so the copy starts from the first.
  def test_a_new_map_shows_under_a_view_past_the_map = assert_new_map_shows(32, 20, 160)

  def test_a_new_map_as_tall_as_the_grid_shows_under_a_view_on_its_last_row = assert_new_map_shows(32, 32, 248)

  def test_a_new_map_on_a_grid_of_sixty_four_shows_under_a_view_far_down = assert_new_map_shows(64, 64, 480)

  private def assert_new_map_shows(across, rows, down)
    game = scrolled_down_show_map_game(across, rows, down)
    program = game.program(console: game_console, for_computer: computer_run?)
    top = down / 8

    # The row at the top of the view, and, two rows back up, the row above it.
    assert_equal shown(ScrolledDownGames.color_at(3, top)), color_down(program, 8, 4) if top < rows
    assert_equal shown(ScrolledDownGames.color_at(3, top - 1)), color_down(program, 14, 12)
    assert_backends_agree(program, frames: [2, 5, 7, 8, 12, 14], name: "DOWNSHOW")
  end

  # The color +y+ pixels down the left edge of the picture after +frames+.
  private def color_down(program, frames, y) = game_player.run(program, frames: frames).screen.pixel(0, y)
end
