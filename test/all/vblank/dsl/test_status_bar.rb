# frozen_string_literal: true

require "test_helper"
require "differential"
require "status_bar_games"

# What a game does with a status bar's handle as it runs: moves its top (`move_to`, read back with
# `top`), and changes one of its cells (`set_tile`). What the bar is and where it shows is the
# verb's own test, test/all/vblank/builder/test_status_bar.rb.
class TestStatusBarHandle < Minitest::Test
  include Differential
  include StatusBarGames

  # The game slides the bar down three rows a pass until it is out of view, and the field shows
  # at the bottom of the screen again. A row past the bottom is the bottom.
  def test_the_bar_slides_down_out_of_view_and_the_field_shows_under_it
    prog = compiled_program("BARSLIDE") do
      StatusBarGames.draw_bar_art(self)
      field = background :field, tiles: :field_tiles, map: Array.new(32) { |r| ((r % 4).zero? ? "o" : "#") * 32 }
      bar = status_bar :score, tiles: :bar_tiles, map: ["#" * 32, "#" * 32], top: screen_height - 16
      step = 0
      game_loop do
        field.scroll_by 0, 1
        bar.move_to bar.top + 3 if step > 1
        step += 1
      end
    end
    bottom = screen_height - 1

    assert_equal GREEN, picture(prog, 2).pixel(8, bottom)
    refute_equal GREEN, picture(prog, 12).pixel(8, bottom), "the bar is out of view"
    refute_equal BLACK, picture(prog, 12).pixel(8, bottom), "and the field is drawn there"
    assert_backends_agree(prog, frames: [4, 6, 12], name: "BARSLIDE")
  end

  # A row above the top of the screen is the top: the whole screen is the bar.
  def test_a_bar_moved_above_the_top_covers_the_whole_screen
    prog = compiled_program("BARTOP") do
      StatusBarGames.draw_bar_art(self)
      field = background :field, tiles: :field_tiles, map: Array.new(32) { |r| ((r % 4).zero? ? "o" : "#") * 32 }
      bar = status_bar :score, tiles: :bar_tiles, map: ["#" * 32, "#" * 32], top: screen_height - 16
      game_loop do
        field.scroll_by 0, 1
        bar.move_to(-20)
      end
    end

    assert_equal GREEN, picture(prog, 4).pixel(8, 8)
    assert_equal BLACK, picture(prog, 4).pixel(8, 40), "past its two rows"
    assert_backends_agree(prog, frames: 4, name: "BARTOP")
  end

  # A menu raised over the field hides the sprites under it. A sprite half over the bar shows only
  # its part above the bar while the bar covers sprites, and all of itself again after.
  def test_a_bar_covering_sprites_hides_the_part_of_a_sprite_under_it
    prog = bar_game_under_a_sprite do |bar, step|
      bar.covers_sprites = true if step == 3
      bar.covers_sprites = false if step == 8
    end
    top = screen_height - BAR_HEIGHT

    assert_equal WHITE, picture(prog, 2).pixel(42, top + 2), "drawn over the bar at first"
    assert_equal GREEN, picture(prog, 6).pixel(42, top + 2), "the bar in front of it"
    assert_equal WHITE, picture(prog, 6).pixel(42, top - 2), "its part above the bar still shows"
    assert_equal WHITE, picture(prog, 12).pixel(42, top + 2), "drawn over the bar again"
    assert_backends_agree(prog, frames: [2, 6, 12], name: "BARCOVER")
  end

  # Moved and covering in one pass, the menu comes up whole: no frame shows the bar at its new row
  # with a sprite over it. The run checks every pass's picture.
  def test_a_bar_raised_and_covering_in_one_pass_hides_the_sprites_on_that_frame
    prog = compiled_program("BARRAISED") do
      StatusBarGames.draw_bar_under_a_sprite(self)
      bar = status_bar :score, tiles: :bar_tiles, map: ["#" * 32, "#" * 32], top: screen_height - BAR_HEIGHT
      sprite :ball, at: [40, screen_height - BAR_HEIGHT - 4]
      step = 0
      game_loop do
        if step == 3
          bar.move_to screen_height - 32
          bar.covers_sprites = true
        end
        step += 1
      end
    end

    assert_equal GREEN, picture(prog, 6).pixel(42, screen_height - BAR_HEIGHT - 2)
  end

  # A bar raised to the top covers every sprite.
  def test_a_bar_at_the_top_of_the_screen_covering_sprites_hides_them_all
    prog = compiled_program("BARATTOP") do
      StatusBarGames.draw_bar_under_a_sprite(self)
      bar = status_bar :score, tiles: :bar_tiles, map: ["#" * 32, "#" * 32], top: screen_height - BAR_HEIGHT
      sprite :ball, at: [40, screen_height - BAR_HEIGHT - 4]
      step = 0
      game_loop do
        if step == 3
          bar.move_to 0
          bar.covers_sprites = true
        end
        step += 1
      end
    end

    refute_equal WHITE, picture(prog, 6).pixel(42, screen_height - BAR_HEIGHT - 2)
  end

  # Whether a bar covers sprites is its own: a scene's bar set to cover leaves the next scene's bar, never
  # set, showing the sprite over it (Reference#exec_place_bar keeps it by the bar's name).
  def test_a_bar_covering_sprites_leaves_the_next_scenes_bar_uncovered
    prog = two_scene_bars_game

    assert_equal GREEN, picture(prog, 3).pixel(44, screen_height - 8), "the first scene's bar covers the sprite"
    assert_equal WHITE, picture(prog, 8).pixel(44, screen_height - 8), "the second scene's bar does not"
    assert_backends_agree(prog, frames: [3, 8], name: "BARSCENE")
  end

  def test_covers_sprites_takes_true_or_false
    error = assert_raises(ArgumentError) { bar_game_under_a_sprite { |bar, _step| bar.covers_sprites = :yes } }

    assert_match(/must be true or false/, error.message)
  end

  # One cell of the bar changes, the way a digit of a score does.
  def test_set_tile_changes_a_cell_of_the_bar
    prog = bar_game { |bar, step| bar.set_tile 3, 0, "o" if step == 2 }
    row = screen_height - 12

    assert_equal GREEN, picture(prog, 2).pixel(28, row)
    assert_equal BLUE, picture(prog, 5).pixel(28, row)
    assert_equal GREEN, picture(prog, 5).pixel(20, row), "the cell beside it"
    assert_backends_agree(prog, frames: 5, name: "BARCELL")
  end

  # Letters by numbers the game works out (StatusBarGames#letters_by_number_game), and a cell at
  # a worked-out column too.
  def test_set_tile_by_a_worked_out_number_counts_through_the_tileset
    prog = letters_by_number_game
    seen = picture(prog, 6)
    row = screen_height - 12

    LETTER_COLORS.each_with_index { |color, at| assert_equal color, seen.pixel((at * 8) + 4, row), "letter #{at}" }
    assert_equal RED, seen.pixel(12, row + 8), "the cell at a worked-out column"
    assert_equal WHITE, seen.pixel(20, row + 8), "the cell beside it"
    assert_backends_agree(prog, frames: 6, name: "BARNUMS")
  end

  # A bar whose line runs every pass keeps the cell the game changed: put up again, it shows as it
  # now is (Reference#put_up_background), as a score's digit stays when the routine that draws the
  # screen runs each frame.
  def test_a_bar_put_up_again_keeps_the_cell_changed
    prog = program do
      screen :tiled
      image(:red_art, "#" => :red) { Minitest::Test::SOLID_TILE }
      image(:blue_art, "#" => :blue) { Minitest::Test::SOLID_TILE }
      image(:green_art, "#" => :green) { Minitest::Test::SOLID_TILE }
      tiles :field_tiles, "#" => :red_art
      tiles :bar_tiles, "#" => :green_art, "o" => :blue_art
      background :field, tiles: :field_tiles, map: Array.new(32) { "#" * 32 }
      step = var :step, 0
      func(:put_up_bar) do
        bar = status_bar :score, tiles: :bar_tiles, map: ["#" * 32, "#" * 32], top: screen_height - BAR_HEIGHT
        bar.set_tile 3, 0, "o" if step == 2
      end
      call :put_up_bar # up before the first frame, and again on every pass
      game_loop do
        call :put_up_bar
        wait_vblank
        step += 1
      end
    end
    row = screen_height - 12

    assert_equal BLUE, picture(prog, 6).pixel(28, row), "the changed cell stays"
    assert_equal GREEN, picture(prog, 6).pixel(20, row), "the cell beside it"
  end

  # ...and the map it was handed, put up again.
  def test_a_bar_put_up_again_keeps_the_map_it_was_handed
    prog = program do
      screen :tiled
      image(:red_art, "#" => :red) { Minitest::Test::SOLID_TILE }
      image(:blue_art, "#" => :blue) { Minitest::Test::SOLID_TILE }
      image(:green_art, "#" => :green) { Minitest::Test::SOLID_TILE }
      tiles :field_tiles, "#" => :red_art
      tiles :bar_tiles, "#" => :green_art, "o" => :blue_art
      background :field, tiles: :field_tiles, map: Array.new(32) { "#" * 32 }
      step = var :step, 0
      func(:put_up_bar) do
        bar = status_bar :score, tiles: :bar_tiles, top: screen_height - BAR_HEIGHT,
                                 map: { green: ["#" * 32, "#" * 32], blue: ["o" * 32, "o" * 32] }
        bar.show_map :blue if step == 2
      end
      game_loop do
        call :put_up_bar
        step += 1
      end
    end

    assert_equal BLUE, picture(prog, 6).pixel(28, screen_height - 12), "the blue map stays"
  end

  # Cells along the bar's top row, a pair a pass, each column worked out as a byte that comes
  # round (the way scrolling text finds its cells). One walks from 252: off the bar's 32 columns
  # until it comes round to 0 and onto it. The other walks from 28 off the bar's right edge, and a
  # column past it must not land on the start of the next row. A row past the bar's two changes
  # nothing either.
  def test_set_tile_at_a_column_worked_out_as_a_byte_changes_only_cells_on_the_bar
    prog = bar_game do |bar, step|
      bar.set_tile((step + 252) & 0xFF, 0, "o")
      bar.set_tile((step + 28) & 0xFF, 0, "o")
      bar.set_tile(step & 0xFF, 2, "o")
    end
    row = screen_height - 12
    seen = picture(prog, 12)

    (0..5).each { |column| assert_equal BLUE, seen.pixel((column * 8) + 4, row), "column #{column}" }
    assert_equal GREEN, seen.pixel((9 * 8) + 4, row), "column 9 is not reached yet"
    (0..9).each { |column| assert_equal GREEN, seen.pixel((column * 8) + 4, row + 8), "the second row's column #{column}" }
    assert_backends_agree(prog, frames: 13, name: "BARBYTE")
  end

  # A whole bar changes at once by showing another of its maps: more cells than a pass can change
  # one at a time, the way a two-row message is cleared.
  def test_show_map_changes_the_whole_bar_in_one_call
    prog = bar_game_with_maps { |bar, step| bar.show_map :blue if step == 3 }
    row = screen_height - 12

    assert_equal GREEN, picture(prog, 2).pixel(28, row)
    assert_equal BLUE, picture(prog, 6).pixel(28, row)
    # The bar's grid is 256 pixels across, and a wider screen shows nothing past it.
    assert_equal BLUE, picture(prog, 6).pixel([screen_width, 256].min - 4, screen_height - 4), "the second row too"
    assert_backends_agree(prog, frames: 6, name: "BARMAP")
  end

  # A cell written in the pass the map changes shows over the new map, not under it: the game
  # clears the bar and writes the first letter of the next message together.
  def test_set_tile_in_the_pass_of_show_map_shows_over_the_new_map
    prog = bar_game_with_maps do |bar, step|
      if step == 2
        bar.show_map :blue
        bar.set_tile 3, 0, "#"
      end
    end
    row = screen_height - 12

    assert_equal GREEN, picture(prog, 6).pixel(28, row), "the cell written after the map"
    assert_equal BLUE, picture(prog, 6).pixel(20, row), "the cell beside it"
    assert_backends_agree(prog, frames: 6, name: "BARMAPCELL")
  end

  # A cell changed on the map that is showing is forgotten when another map goes up, and the first
  # map comes back as it was declared. The cell here is changed in the very pass the map goes, so
  # the new map must replace it even though the cell has not reached the screen yet.
  def test_show_map_forgets_a_cell_changed_before_it
    prog = bar_game_with_maps do |bar, step|
      if step == 2
        bar.set_tile 3, 0, "o"
        bar.show_map :blue
      end
      bar.show_map :green if step == 5
    end
    row = screen_height - 12

    assert_equal GREEN, picture(prog, 9).pixel(28, row)
    assert_backends_agree(prog, frames: 9, name: "BARMAPBACK")
  end

  # Showing the map that is up leaves a cell the game changed on it alone.
  def test_show_map_of_the_map_up_changes_nothing
    prog = bar_game_with_maps do |bar, step|
      bar.set_tile 3, 0, "o" if step == 2
      bar.show_map :green if step == 3
    end
    row = screen_height - 12

    assert_equal BLUE, picture(prog, 6).pixel(28, row)
    assert_backends_agree(prog, frames: 6, name: "BARMAPSAME")
  end
end
