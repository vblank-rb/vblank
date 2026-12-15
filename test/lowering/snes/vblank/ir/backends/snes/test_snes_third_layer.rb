# frozen_string_literal: true

require "test_helper"

# A status bar on the third layer, beside two backgrounds (SNES::Lowering::Picture
# .third_layer?): its tiles are four-colour, from eight lists of three colours, and
# a bar whose art does not fit that is refused by name. A bar of many lists, its cells changed as
# a score's are, is drawn as the interpreter draws it on every pass.
class TestSNESThirdLayer < Minitest::Test
  SNES = VBlank::IR::Backends::SNES

  # Five tiles of three colours each, none shared, so the bar takes five of its eight lists and
  # two of the backgrounds' lists hold them.
  BAR_COLORS = [
    [0x001F, 0x03E0, 0x7C00], [0x7FFF, 0x03FF, 0x7C1F], [0x7FE0, 0x0010, 0x0200],
    [0x4000, 0x4210, 0x0210], [0x4010, 0x2108, 0x5294]
  ].freeze
  PIXEL_KEYS = %w[x y z w].freeze

  def test_a_bar_of_five_lists_and_a_changing_cell_is_drawn_as_the_interpreter_draws_it
    run = SNES::CheckedRun.new.run(game_with_bar(BAR_COLORS), frames: 12)

    assert_operator run[:tick], :>=, 10
  end

  def test_a_bar_tile_of_four_colours_is_refused_naming_the_bar_and_the_tile
    colors = [[0x001F, 0x03E0, 0x7C00, 0x7FFF]]
    error = assert_raises(SNES::Art::ThirdLayerArtTooColorful) { SNES.new.build(game_with_bar(colors)) }

    assert_match(/:score/, error.message)
    assert_match(/:bar_art_0/, error.message)
    assert_match(/four colours/, error.message)
  end

  def test_a_bar_of_more_colours_than_eight_lists_hold_is_refused
    colors = Array.new(9) { |n| [(n + 1) * 0x0421, (n + 1) * 0x0401, (n + 1) * 0x0021] }
    error = assert_raises(SNES::Art::ThirdLayerArtTooColorful) { SNES.new.build(game_with_bar(colors)) }

    assert_match(/8 lists of 3 colours/, error.message)
  end

  # A bar on the third layer that walks its colours (`draw_with`), up from black and past its last
  # step back to its own: its eight lists of three are written again on the pass the game names
  # another step, each colour as the list and place it was drawn at gives it. Green is in both of
  # the bar's lists, at different places, and the two greens walk apart.
  def test_a_held_bar_walking_its_colours_up_from_black_is_drawn_as_the_interpreter_draws_it
    run = SNES::CheckedRun.new.run(game_with_walking_bar, frames: 8)

    assert_operator run[:step], :>=, 6
  end

  # Only the cells above the row are shown by the third layer alone, so a see-through tile that none
  # of them uses (in the set but not the map, or in rows below the held row) cannot show the arena.
  def test_a_held_tile_with_see_through_pixels_no_cell_uses_builds_and_plays_alike
    run = SNES::CheckedRun.new.run(game_with_unseen_holes, frames: 4)

    assert_operator run[:pass], :>=, 2
  end

  def test_a_held_tile_with_see_through_pixels_only_below_the_row_builds_and_plays_alike
    run = SNES::CheckedRun.new.run(game_with_unseen_holes(row_below: true), frames: 4)

    assert_operator run[:pass], :>=, 2
  end

  # A set_tile can put any tile of the set in view, so one with see-through pixels is still refused.
  def test_a_held_tile_a_set_tile_can_show_is_still_refused
    error = assert_raises(SNES::Art::HeldArtSeeThrough) { SNES.new.build(game_with_unseen_holes(changes: true)) }

    assert_match(/:holey_art has see-through pixels/, error.message)
  end

  # A background held above a row beside two others goes on the third layer too, and shows alone
  # above its row: a tile it cannot draw in four colours is refused as a bar's is, and so is one
  # that could show the arena behind it, which that layer cannot.
  def test_a_held_tile_of_four_colours_is_refused_naming_the_background_and_the_tile
    error = assert_raises(SNES::Art::ThirdLayerArtTooColorful) { SNES.new.build(game_with_held([0x001F, 0x03E0, 0x7C00, 0x7FFF])) }

    assert_match(/background :top/, error.message)
    assert_match(/:top_art/, error.message)
    assert_match(/four colours/, error.message)
  end

  def test_a_held_tile_with_see_through_pixels_is_refused
    error = assert_raises(SNES::Art::HeldArtSeeThrough) { SNES.new.build(game_with_held([0x001F, 0x0000])) }

    assert_match(/:top_art has see-through pixels/, error.message)
  end

  def test_a_held_map_with_empty_cells_that_can_scroll_into_view_is_refused
    error = assert_raises(SNES::Art::HeldArtSeeThrough) { SNES.new.build(game_with_held([0x001F, 0x03E0], scrolls: true)) }

    assert_match(/empty cells/, error.message)
  end

  def test_a_held_background_behind_the_arena_is_refused
    error = assert_raises(SNES::Lowering::NotMadeYet) { SNES.new.build(game_with_held([0x001F, 0x03E0], first: true)) }

    assert_match(/behind another background/, error.message)
  end

  def test_a_held_map_that_fills_its_rows_and_never_scrolls_builds
    refute_nil SNES.new.build(game_with_held([0x001F, 0x03E0]))
  end

  def test_the_see_through_refusal_names_alone
    error = assert_raises(SNES::Art::HeldArtSeeThrough) { SNES.new.build(game_with_held([0x001F, 0x0000])) }

    assert_match(/alone: true/, error.message)
  end

  # Shown alone (`alone: true`), the interpreter draws nothing else above the row either, so see-through
  # pixels, empty cells and a place behind the arena all build.
  def test_a_held_background_shown_alone_builds_see_through_scrolled_and_behind_the_arena
    refute_nil SNES.new.build(game_with_held([0x001F, 0x0000], scrolls: true, first: true, alone: true))
  end

  # The third layer's background switched off with `hide` needs a window, as a box does, and the
  # refusal says `hide`, not the box's verb.
  def test_a_hidden_background_on_the_third_layer_is_refused_naming_hide
    error = assert_raises(SNES::Lowering::NotMadeYet) { SNES.new.build(game_with_held([0x001F, 0x03E0], hides: true)) }

    assert_match(/`hide`/, error.message)
    refute_match(/show_only_inside/, error.message)
  end

  # The arena of game_with_bar and a background of four rows held above row 32, its one tile in
  # stripes of +colors+; +scrolls+ moves it every pass, +first+ declares it before the arena,
  # behind it, +alone+ shows it alone above its row, and +hides+ switches it off every pass.
  private def game_with_held(colors, scrolls: false, first: false, alone: false, hides: false)
    game = VBlank.game("CHECK1", consoles: %i[gba]) do
      screen :tiled
      image(:ground, "a" => 0x0118, "b" => 0x0231) { "abababab\n" * 8 }
      image(:cloud, "." => :transparent, "w" => :white) { "ww....ww\n" * 8 }
      keys = PIXEL_KEYS.first(colors.length)
      image(:top_art, keys.zip(colors).to_h) { "#{(keys * 8).join[0, 8]}\n" * 8 }
      tiles :arena_tiles, "#" => :ground
      tiles :cloud_tiles, "o" => :cloud
      tiles :top_tiles, "t" => :top_art
      top = background :top, tiles: :top_tiles, map: Array.new(4) { "t" * 32 }, above_row: 32, alone: alone if first
      background :arena, tiles: :arena_tiles, map: Array.new(32) { "#" * 32 }
      background :clouds, tiles: :cloud_tiles, map: Array.new(32) { "o   " * 8 }
      top = background :top, tiles: :top_tiles, map: Array.new(4) { "t" * 32 }, above_row: 32, alone: alone unless first
      game_loop do
        top.scroll_by 0, 1 if scrolls
        top.hide if hides
      end
    end
    game.program(console: :gba).copy.tap { |program| program.console = :snes }
  end

  # The arena and cloud of game_with_held, and a background of four rows held above row 32 whose set
  # holds a see-through tile (:holey_art) beside a solid one. No cell of the four rows shows the
  # see-through tile unless +row_below+ puts it in a fifth row, which is below the held row, or
  # +changes+ lets a set_tile put it in view on the third pass.
  private def game_with_unseen_holes(row_below: false, changes: false)
    game = VBlank.game("CHECK2", consoles: %i[gba]) do
      screen :tiled
      image(:ground, "a" => 0x0118, "b" => 0x0231) { "abababab\n" * 8 }
      image(:cloud, "." => :transparent, "w" => :white) { "ww....ww\n" * 8 }
      image(:top_art, "x" => 0x001F, "y" => 0x03E0) { "xyxyxyxy\n" * 8 }
      image(:holey_art, "." => :transparent, "y" => 0x03E0) { "y.y.y.y.\n" * 8 }
      tiles :top_tiles, "t" => :top_art, "h" => :holey_art
      tiles :arena_tiles, "#" => :ground
      tiles :cloud_tiles, "o" => :cloud
      background :arena, tiles: :arena_tiles, map: Array.new(32) { "#" * 32 }
      background :clouds, tiles: :cloud_tiles, map: Array.new(32) { "o   " * 8 }
      map = Array.new(4) { "t" * 32 }
      map += ["h" * 32] if row_below
      top = background :top, tiles: :top_tiles, map: map, above_row: 32
      pass = var :pass, 0
      game_loop do
        pass += 1
        top.set_tile 0, 0, "h" if changes && pass == 3
      end
    end
    game.program(console: :gba).copy.tap { |program| program.console = :snes }
  end

  # An arena of two colours, a cloud layer over it, and a bar of one tile for each list of colours
  # in +bar_colors+, each tile those colours in stripes. One of the bar's cells takes the last tile
  # on the fifth pass.
  private def game_with_bar(bar_colors)
    game = VBlank.game("CHECK3", consoles: %i[gba]) do
      screen :tiled
      image(:ground, "a" => 0x0118, "b" => 0x0231) { "abababab\n" * 8 }
      image(:cloud, "." => :transparent, "w" => :white) { "ww....ww\n" * 8 }
      bar_colors.each_with_index do |colors, n|
        keys = PIXEL_KEYS.first(colors.length)
        image(:"bar_art_#{n}", keys.zip(colors).to_h) { "#{(keys * 8).join[0, 8]}\n" * 8 }
      end
      tiles :arena_tiles, "#" => :ground
      tiles :cloud_tiles, "o" => :cloud
      tiles :bar_tiles, bar_colors.each_index.to_h { |n| [n.to_s, :"bar_art_#{n}"] }
      background :arena, tiles: :arena_tiles, map: Array.new(32) { "#" * 32 }
      clouds = background :clouds, tiles: :cloud_tiles, map: Array.new(32) { "o   " * 8 }
      row = bar_colors.each_index.map(&:to_s).join
      bar = status_bar :score, tiles: :bar_tiles, map: [(row * 32)[0, 32], (row * 32)[0, 32]], top: 208
      tick = var :tick, 0
      game_loop do
        tick += 1
        clouds.scroll_by 1, 1
        bar.set_tile 3, 1, (bar_colors.length - 1).to_s if tick == 5
      end
    end
    game.program(console: :gba).copy.tap { |program| program.console = :snes }
  end

  # The arena and clouds of game_with_bar, and a bar of four rows held above row 32, shown alone
  # there, of two tiles: one drawn from :sea (red and green) and one from :sky (green and blue),
  # walking from black through a dim step to colours of its own, then off the end, back to the
  # colours it was drawn in.
  WALKING_BAR_STEPS = {
    sea: [[:transparent, 0x0000, 0x0000], [:transparent, 0x000F, 0x01E0], %i[transparent orange yellow]],
    sky: [[:transparent, 0x0000, 0x0000], [:transparent, 0x01E0, 0x3C00], %i[transparent cyan magenta]]
  }.freeze
  private def game_with_walking_bar
    steps = WALKING_BAR_STEPS
    stripes = Array.new(64) { |i| (i % 8) < 4 ? 1 : 2 }
    game = VBlank.game("CHECK4", consoles: %i[gba]) do
      screen :tiled
      image(:ground, "a" => 0x0118, "b" => 0x0231) { "abababab\n" * 8 }
      image(:cloud, "." => :transparent, "w" => :white) { "ww....ww\n" * 8 }
      colors :sea, %i[transparent red green]
      colors :sky, %i[transparent green blue]
      steps.each { |list, lists| lists.each_with_index { |shades, n| colors :"#{list}#{n}", shades } }
      image :water, width: 8, height: 8, places: stripes, colors: :sea
      image :air, width: 8, height: 8, places: stripes, colors: :sky
      tiles :arena_tiles, "#" => :ground
      tiles :cloud_tiles, "o" => :cloud
      tiles :bar_tiles, "~" => :water, "^" => :air
      background :arena, tiles: :arena_tiles, map: Array.new(32) { "#" * 32 }
      clouds = background :clouds, tiles: :cloud_tiles, map: Array.new(32) { "o   " * 8 }
      bar = background :bar, tiles: :bar_tiles, map: Array.new(4) { "~^" * 16 }, above_row: 32, alone: :without_sprites
      step = var :step, 0
      shades = steps.to_h { |list, lists| [list, lists.each_index.map { |n| :"#{list}#{n}" }] }
      game_loop do
        clouds.scroll_by 1, 1
        bar.draw_with(shades, showing: step)
        step += 1
      end
    end
    game.program(console: :gba).copy.tap { |program| program.console = :snes }
  end
end
