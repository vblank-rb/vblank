# frozen_string_literal: true

require "test_helper"
require "pack_cells_in_front_tests"

# A background's marked cells in front of the sprites, on a Super Nintendo: each map word of a
# marked tile has its priority bit (bit 13), and every sprite row is written at priority 2, which
# Mode 1 draws under BG1's and BG2's marked cells and over their other ones (fullsnes, "SNES PPU
# Priority"). A mix this build cannot draw as the interpreter does is refused in words.
class TestSNESCellsInFront < Minitest::Test
  include PackCellsInFrontGames

  SNES = VBlank::IR::Backends::SNES

  # The priority bit of a map word, and the priority bits of a sprite row's attribute byte.
  CELL_PRIORITY = 0x2000
  SPRITE_PRIORITY = 0x30

  private def snes_options = VBlank::Cartridge::Options.new(console: :snes)

  # The video memory and sprite table bsnes holds after a few frames of +program+.
  private def memories_after(folder, program, frames: 4)
    path = File.join(folder, "cells.sfc")
    SNES.new.build(program).write(path)
    core = VBlank::Diagnostics::Emulator.open_snes(path, save_dir: folder)
    frames.times { core.run_frame }
    memories = [core.vram.dup, core.oam.dup]
    core.destroy
    memories
  end

  # The priority bits of the rows of the sprite table on the screen.
  private def shown_priorities(oam)
    (0...128).select { |row| oam.getbyte((row * 4) + 1) < 224 }
             .map { |row| (oam.getbyte((row * 4) + 3) & SPRITE_PRIORITY) >> 4 }.uniq
  end

  # Whether each of the made-up map's cells that draws a tile has its priority bit, as the map of
  # +layer+ (0 is BG1, 1 is BG2) has them in video memory.
  private def cell_priorities(vram, layer: 0)
    CELLS.each_with_index.reject { |(tile, _), _| tile.zero? }.map do |_, at|
      address = SNES::Runtime::Picture.cell_address(layer, at % ACROSS, at / ACROSS, third_layer: false)
      vram.byteslice(address * 2, 2).unpack1("v").anybits?(CELL_PRIORITY)
    end
  end

  private def marks = CELLS.reject { |tile, _| tile.zero? }.map(&:last)

  def test_marked_cells_have_the_priority_bit_and_sprites_are_drawn_under_them
    Dir.mktmpdir do |folder|
      vram, oam = memories_after(folder, front_game(folder, options: snes_options))

      assert_equal marks, cell_priorities(vram)
      assert_equal [2], shown_priorities(oam)
    end
  end

  def test_a_game_with_no_marked_cells_keeps_its_sprites_over_every_cell
    Dir.mktmpdir do |folder|
      vram, oam = memories_after(folder, front_game(folder, cells_in_front: nil, options: snes_options))

      assert_equal [false] * marks.length, cell_priorities(vram)
      assert_equal [3], shown_priorities(oam)
    end
  end

  def test_marked_cells_of_the_background_behind_have_the_priority_bit
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |marked|
        layers :field, :post
        layer(:field) { background :machine, **marked }
        layer(:post) { background :post, tiles: :set, map: ["    ", " #  "] }
      end

      vram, = memories_after(folder, program)

      assert_equal marks, cell_priorities(vram, layer: 1)
      SNES::CheckedRun.new.run(program, frames: 4)
    end
  end

  def test_two_marked_backgrounds_have_the_priority_bit_each
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |marked|
        layers :field, :post
        layer(:field) { background :machine, **marked }
        layer(:post) { background :post, **marked }
      end

      vram, = memories_after(folder, program)

      assert_equal marks, cell_priorities(vram, layer: 0)
      assert_equal marks, cell_priorities(vram, layer: 1)
      SNES::CheckedRun.new.run(program, frames: 4)
    end
  end

  # A marked game's sprite rows are written at their priority, so placing a sprite is the same code
  # as in a game with no marks.
  def test_cells_in_front_add_no_code_to_the_sprite_placing
    Dir.mktmpdir do |folder|
      sizes = [true, nil].map do |marks_wanted|
        program = front_game(folder, cells_in_front: marks_wanted, options: snes_options)
        SNES.new.build(program).built.bytes.fetch(:code)
      end

      assert_equal sizes.last, sizes.first
    end
  end

  # A background held above a row on the third layer is in no other's way: the sprite behind it
  # there stays in front of every other background.
  def test_a_sprite_behind_a_held_background_on_the_third_layer_builds_with_cells_in_front
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |marked|
        full = Array.new(32) { "#" * 32 }
        layers :back, :field, :actors, :top
        layer(:back) { background :floor, tiles: :set, map: full }
        layer(:field) { background :machine, **marked }
        layer :actors do
          image :walker, width: SPRITE_SIDE, height: SPRITE_SIDE, data: Array.new(SPRITE_SIDE * SPRITE_SIDE, SPRITE_COLOR)
          sprite :walker, at: SPRITE_AT
        end
        layer(:top) { background :bar, tiles: :set, map: full, above_row: 8, alone: :without_sprites }
      end

      SNES::CheckedRun.new.run(program, frames: 4)
    end
  end

  def test_marked_cells_on_the_third_layer_with_a_sprite_behind_are_refused_as_the_third_layers
    Dir.mktmpdir do |folder|
      message = refusal_of_game(folder) do |marked|
        full = Array.new(32) { "#" * 32 }
        layers :back, :field, :actors, :top
        layer(:back) { background :floor, tiles: :set, map: full }
        layer(:field) { background :rug, tiles: :set, map: full }
        layer :actors do
          image :walker, width: SPRITE_SIDE, height: SPRITE_SIDE, data: Array.new(SPRITE_SIDE * SPRITE_SIDE, SPRITE_COLOR)
          sprite :walker, at: SPRITE_AT
        end
        layer(:top) { background :machine, **marked, above_row: 8, alone: :without_sprites }
      end

      assert_match(/held above a row beside two other backgrounds/, message)
    end
  end

  private def refusal_of_game(folder, &shape)
    program = game_of(folder, &shape)
    assert_raises(SNES::Lowering::NotMadeYet) { SNES.new.build(program) }.message
  end

  # A see-through sprite over the marked cells is mixed with what is behind it, and a marked
  # cell's drawn pixels are over the mix, as the interpreter paints them.
  def test_a_see_through_sprite_is_mixed_under_the_cells_in_front
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |marked|
        layers :floor, :field, :glass
        layer(:floor) { background :floor, tiles: :set, map: Array.new(32) { "#" * 32 } }
        layer(:field) { background :machine, **marked }
        layer :glass, transparency: 50 do
          image :walker, width: SPRITE_SIDE, height: SPRITE_SIDE, data: Array.new(SPRITE_SIDE * SPRITE_SIDE, SPRITE_COLOR)
          sprite :walker, at: SPRITE_AT
        end
      end

      SNES::CheckedRun.new.run(program, frames: 4)
    end
  end

  # A game of the made-up map with its cells in front, the block its layers and what else it has.
  private def game_of(folder, &shape)
    from = front_original(folder)
    b = VBlank::Builder.new(options: snes_options)
    b.instance_eval do
      screen :tiled
      pack = data_pack from: from, version: "1" do |slots|
        slots.tiles :video, at: TILES_AT, count: PLACES.length, colors: 16
        slots.colors :palette, at: COLORS_AT, count: 32
        slots.numbers :map, at: MAP_AT, count: CELLS.length, width: :half, signed: false
      end
      image(:wall, "#" => :gray) { "########\n" * 8 }
      tiles :set, "#" => :wall
      marked = { tiles: pack[:video], map: pack[:map], colors: pack[:palette], across: ACROSS, cells_in_front: true }
      instance_exec(marked, &shape)
      game_loop { wait_vblank }
    end
    b.finalize_program
    b.program
  end

  def test_a_sprite_behind_a_background_in_a_game_with_cells_in_front_is_refused
    Dir.mktmpdir do |folder|
      message = refusal_of_game(folder) do |marked|
        layers :back, :field
        layer(:field) { background :machine, **marked }
        layer :back do
          image :walker, width: SPRITE_SIDE, height: SPRITE_SIDE, data: Array.new(SPRITE_SIDE * SPRITE_SIDE, SPRITE_COLOR)
          sprite :walker, at: SPRITE_AT
        end
      end

      assert_match(/a sprite behind a background/, message)
      assert_match(/cells_in_front: true/, message)
    end
  end

  def test_cells_in_front_on_a_background_held_above_a_row_beside_two_others_are_refused
    Dir.mktmpdir do |folder|
      message = refusal_of_game(folder) do |marked|
        full = Array.new(32) { "#" * 32 }
        layers :back, :middle, :top
        layer(:back) { background :floor, tiles: :set, map: full }
        layer(:middle) { background :rug, tiles: :set, map: full }
        layer(:top) { background :machine, **marked, above_row: 8, alone: true }
      end

      assert_match(/held above a row beside two other backgrounds/, message)
      assert_match(/cells_in_front: true/, message)
      assert_match(/take one of the other two backgrounds off the screen/, message)
      refute_match(/above_row/, message)
    end
  end

  def test_cells_in_front_in_a_see_through_layer_are_refused
    Dir.mktmpdir do |folder|
      message = refusal_of_game(folder) do |marked|
        layers :back, :glass
        layer(:back) { background :floor, tiles: :set, map: Array.new(32) { "#" * 32 } }
        layer(:glass, transparency: 50) { background :machine, **marked }
      end

      assert_match(/see-through layer/, message)
      assert_match(/cells_in_front: true/, message)
    end
  end
end
