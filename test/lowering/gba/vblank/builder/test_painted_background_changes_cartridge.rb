# frozen_string_literal: true

require "test_helper"
require "differential"
require "all/vblank/builder/test_painted_background_changes"

# The Advance cartridge of a game that changes a background while a painted screen is up. Each game
# halts, and the picture it stops on is compared with the interpreter's: on the painted title, and
# on the field after it. What the games show is asked of every run in
# test/all/vblank/builder/test_painted_background_changes.rb.
class TestPaintedBackgroundChangesCartridge < Minitest::Test
  include PaintedBackgroundChangeGames
  include Differential

  def test_set_tile = assert_same_pictures(set_tile)
  def test_set_tile_at_a_worked_out_cell = assert_same_pictures(set_tile_along)
  def test_set_tile_on_a_held_background = assert_same_pictures(set_tile_along, held: true)
  def test_set_tile_on_a_big_map = assert_same_pictures(set_tile_along, map: WIDE)
  def test_fill_tiles = assert_same_pictures(fill_tiles)
  def test_restore_cells = assert_same_pictures(restore_cells)
  def test_show_map = assert_same_pictures(show_map, map: { day: STRIPES, night: NIGHT })
  def test_scroll = assert_same_pictures(scroll_by)
  def test_scroll_of_a_big_map = assert_same_pictures(scroll_by, map: WIDE)
  def test_show_only_inside = assert_same_pictures(show_only_inside)
  def test_hide = assert_same_pictures(hide)
  def test_draw_with = assert_same_pictures(draw_with)
  def test_draw_with_over_a_painting_of_many_colours = assert_same_pictures(draw_with, shades: true)
  def test_hiding_every_background = assert_same_pictures(hide_all, of: :all)
  def test_a_canvas_drawn_into = assert_same_pictures(draw_on_board, of: :board)
  def test_a_status_bar_moved = assert_same_pictures(move_bar, of: :bar)
  def test_a_status_bar_s_set_tile = assert_same_pictures(bar_set_tile, of: :bar)
  def test_a_turned_background = assert_same_pictures(turn, tiled: :rotozoom, from: :loop)
  def test_set_tile_from_the_game_loop = assert_same_pictures(set_tile, from: :loop)

  private def assert_same_pictures(change, **declared)
    [false, true].each do |tear_free|
      assert_same_picture(title_game(change, halting_on: 6, tear_free: tear_free, **declared), halting_on: 6)
    end
    assert_same_picture(title_game(change, halting_on: 8, leaving_on: 4, **declared), halting_on: 8)
  end

  # Each game halts on its +halting_on+th pass, and the console is given room to reach it.
  private def assert_same_picture(program, halting_on:)
    assert_backends_agree(program, frames: halting_on, console_frames: halting_on + 30)
  end
end
