# frozen_string_literal: true

require "test_helper"
require "differential"

# Tiled backgrounds (`tiles` + `background`): draw a level out of a small set of
# reusable tile images stamped onto a grid by a character map. This is the
# hide-the-hardware surface — the dev writes tiles and a map, never charblocks or
# background-control registers. These assert the observable result: the right tile
# lands in the right grid cell, on the interpreter and on real hardware.
#
# (This is the surface + static rendering; the hardware tile-mode lowering that
# makes it efficient and scrollable is the next slice. The user code here does not
# change when that lands.)
#
# The same board on the Advance's cartridge, read in the emulator, is in
# test/lowering/gba/vblank/builder/test_tiled_background_cartridge.rb.
class TestTiledBackground < Minitest::Test
  include Differential

  # A 4x4 solid tile of one color, as ASCII art (small, so the grid math is easy
  # to read: cell (c, r) covers x 4c..4c+3, y 4r..4r+3).
  private def solid_tile(builder, name, color)
    builder.image(name, "#" => color) { "####\n####\n####\n####" }
  end

  # Build a 2x2 checker of two tiles and return the finished interpreter run.
  private def checker_program
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      clear_screen :black
    end
    solid_tile(b, :red_tile, :red)
    solid_tile(b, :blue_tile, :blue)
    b.instance_eval do
      tiles :checker, "R" => :red_tile, "B" => :blue_tile
      background :board, tiles: :checker, map: <<~MAP
        RB
        BR
      MAP
    end
    b.finalize_program
    b.program
  end

  def test_each_tile_lands_in_its_grid_cell
    i = game_player.run(checker_program)
    red = Color.resolve(:red)
    blue = Color.resolve(:blue)
    # 4x4 tiles: cell (0,0)=R, (1,0)=B, (0,1)=B, (1,1)=R.
    assert_equal red,  i.screen.pixel(0, 0), "cell (0,0) is the red tile"
    assert_equal blue, i.screen.pixel(4, 0), "cell (1,0) is the blue tile (one tile over)"
    assert_equal blue, i.screen.pixel(0, 4), "cell (0,1) is the blue tile (one tile down)"
    assert_equal red,  i.screen.pixel(4, 4), "cell (1,1) is the red tile"
  end

  # Declaring one name twice keeps what the program already said about it.
  #
  # A background gathers facts over a whole program — it is declared, and then scrolled,
  # turned or handed another map, possibly from another file. The scroll is not written
  # where the author asked for it: it is moved to the gap between frames, because the
  # display re-reads a background's position for every line it draws and writing it
  # mid-picture shifts only the lines below and tears the screen in half.
  #
  # So a second `background :same_name` that dropped what was already known would leave
  # that scroll where it was written, and the game would tear. This asserts where the
  # write sits rather than what the picture looks like, because both placements draw the
  # same picture on a headless run — the difference is a race against the display.
  def test_declaring_a_background_twice_keeps_its_scroll_in_the_gap_between_frames
    b = Builder.new
    b.instance_eval do
      screen :tiled
      image(:red_tile, "#" => :red) { "####\n####\n####\n####" }
      map = Array.new(20) { "R" * 30 }
      tiles :set, "R" => :red_tile
      field = background :field, tiles: :set, map: map
      background :field, tiles: :set, map: map # the same name again
      game_loop do
        wait_vblank
        field.scroll_by 1, 0
      end
    end
    b.finalize_program

    body = b.program.walk.find { |node| node.kind == :loop }.children.map(&:kind)
    assert_equal 1, body.index(:scroll_background),
                 "the scroll is written right after the wait, not where it was called: #{body.inspect}"
  end

  def test_a_blank_map_cell_leaves_the_background_showing
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      clear_screen :green # the field behind the tiles
    end
    solid_tile(b, :red_tile, :red)
    b.instance_eval do
      tiles :sparse, "R" => :red_tile
      background :spots, tiles: :sparse, map: ["R ", " R"] # a space = empty cell
    end
    b.finalize_program
    i = game_player.run(b.program)
    assert_equal Color.resolve(:red),   i.screen.pixel(0, 0), "cell (0,0) has a tile"
    assert_equal Color.resolve(:green), i.screen.pixel(4, 0), "cell (1,0) is blank — the field shows"
  end

  # --- Guardrail behavior (friendly, non-jargon errors) ---

  def test_an_undefined_tile_image_is_a_friendly_error
    b = Builder.new
    err = assert_raises(ArgumentError) do
      b.instance_eval { tiles :bad, "#" => :nonexistent }
    end
    assert_match(/not a defined image/, err.message)
  end

  def test_a_map_character_not_in_the_tileset_is_a_friendly_error
    b = Builder.new
    err = assert_raises(ArgumentError) do
      b.instance_eval do
        image(:red_tile, "#" => :red) { "####\n####\n####\n####" }
        tiles :one, "R" => :red_tile
        background :oops, tiles: :one, map: "RX" # X is unmapped
      end
    end
    assert_match(/not in tileset/, err.message)
  end

  def test_mismatched_tile_sizes_are_a_friendly_error
    b = Builder.new
    err = assert_raises(ArgumentError) do
      b.instance_eval do
        image(:small, "#" => :red) { "####\n####\n####\n####" }   # 4x4
        image(:big, "#" => :blue) { "########\n########" }        # 8x2
        tiles :mixed, "s" => :small, "b" => :big
      end
    end
    assert_match(/same size/, err.message)
  end

  def test_a_ragged_map_is_a_friendly_error
    b = Builder.new
    err = assert_raises(ArgumentError) do
      b.instance_eval do
        image(:red_tile, "#" => :red) { "####\n####\n####\n####" }
        tiles :one, "R" => :red_tile
        background :ragged, tiles: :one, map: "RRR\nRR" # rows 3 and 2 wide
      end
    end
    assert_match(/same length/, err.message)
  end

  # A background on a layer is declared once and the console draws it every frame from then
  # on, so one written inside the game loop is in the wrong place, on either screen that has
  # layers — put up again on every pass, the two backends draw two different pictures.
  def test_a_background_declared_inside_the_game_loop_is_a_friendly_error
    [:tiled, :rotozoom].each do |screen_kind|
      b = Builder.new
      err = assert_raises(ArgumentError, "on screen :#{screen_kind}") do
        b.instance_eval do
          screen screen_kind
          image(:grass, "#" => :green) { Array.new(8, "#" * 8).join("\n") }
          tiles :field, "#" => :grass
          meadow = Array.new(16) { "#" * 16 }
          game_loop do
            background :meadow, tiles: :field, map: meadow if held(:a)
          end
        end
      end
      assert_match(/above your game_loop/, err.message)
      assert_match(/inside a scene/, err.message)
    end
  end

  # The shape the mistake was found in: scenery from two areas, each map bigger than the
  # console's grid.
  def test_a_background_of_several_areas_inside_the_game_loop_is_a_friendly_error
    b = Builder.new
    err = assert_raises(ArgumentError) do
      b.instance_eval do
        screen :tiled
        image(:grass, "#" => :green) { Array.new(8, "#" * 8).join("\n") }
        tiles :field, "#" => :grass
        image(:sand, "#" => :yellow) { Array.new(8, "#" * 8).join("\n") }
        tiles :beach, "#" => :sand
        hill = Array.new(80) { "#" * 100 }
        shore = Array.new(80) { "#" * 100 }
        game_loop do
          background :ground, tiles: { meadow: :field, coast: :beach },
                              map: { meadow: { hill: hill }, coast: { shore: shore } }
        end
      end
    end
    assert_match(/background :ground once, above your game_loop/, err.message)
  end

  # A bitmap background is painted into the picture where it is written, the way `blit` is,
  # so painting one on every pass is what the program said and builds.
  def test_a_bitmap_background_inside_the_game_loop_builds
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      image(:red_tile, "#" => :red) { "####\n####\n####\n####" }
      tiles :checker, "R" => :red_tile
      game_loop do
        background :board, tiles: :checker, map: ["RR"]
      end
    end
    b.finalize_program
    assert_equal Color.resolve(:red), game_player.run(b.program, frames: 2).screen.pixel(4, 0)
  end

  # The console draws its sprites over its backgrounds whenever a background went up, so one put up
  # while a sprite is on the screen does not cover it, on the frame it goes up or after.
  def test_a_background_put_up_while_a_sprite_is_on_the_screen_stays_behind_it
    b = Builder.new
    b.instance_eval do
      screen :tiled
      image(:dot, "#" => :red) { Array.new(8, "#" * 8).join("\n") }
      image(:ball, "#" => :white) { Array.new(8, "#" * 8).join("\n") }
      tiles :over, "#" => :dot
      sprite :ball, at: [4, 4]
      3.times { wait_vblank }
      background :late, tiles: :over, map: ["##", "##"]
      game_loop { wait_vblank }
    end
    b.finalize_program
    white = Color.resolve(:white)

    (2..5).each do |frames|
      screen = game_player.run(b.program, frames: frames).screen

      assert_equal white, screen.pixel(5, 5), "the sprite at frame #{frames}"
      assert_equal white, screen.pixel(11, 11), "the sprite's far corner at frame #{frames}"
    end
    assert_equal Color.resolve(:red), game_player.run(b.program, frames: 5).screen.pixel(13, 13), "the background"
    assert_backends_agree(b.program, frames: [6, 9], name: "BGSPRITE")
  end

  # In tile mode the console's tile hardware only handles 8x8 tiles, so a tileset
  # of another size gets a friendly build error naming the fix (rather than a black
  # screen). Bitmap mode has no such limit — it stamps any size — so this is only
  # about screen :tiled.
  def test_tiled_mode_requires_8x8_tiles
    b = Builder.new
    b.instance_eval { screen :tiled }
    solid_tile(b, :small, :red) # 4x4
    b.instance_eval do
      tiles :set, "R" => :small
      background :bg, tiles: :set, map: "R"
    end
    b.finalize_program
    err = assert_raises(GBA::LoweringError) { GBA.new.lower(b.program) }
    assert_match(/8x8 tiles/, err.message)
  end
end
