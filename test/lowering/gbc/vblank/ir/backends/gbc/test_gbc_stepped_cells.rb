# frozen_string_literal: true

require "test_helper"

# A counted loop that changes the cells of a background at a column and a row it steps
# (`360.times { |i| field.set_tile i % 20, i / 20, "." }`, IR::StepsBesideTurn) stores them straight
# into the shadow of the map as it goes, a run of cells and then its marks for the blank to copy
# (Lowering::Picture#emit_stepped_cells). Every game here is checked against the interpreter on each
# pass, so the picture and the loop's own numbers are the interpreter's. A loop where anything
# between the turns could move the grid, or where a cell could be off the map, changes each cell
# where its place is worked out instead, and the tests of those say so by the instruction the
# stepped loop's stores are made of, SET 3,H (0xCB 0xDC: the colours are 0x800 on from the tiles).
class TestGBCSteppedCells < Minitest::Test
  GBC = VBlank::IR::Backends::GBC

  # The colours of a cell are written after SET 3,H, and the pointer put back with RES 3,H.
  SET_3_H = "\xCB\xDC".b

  # One loop of every shape of ending: part of a row, one row, whole rows, and a last part row.
  def test_a_stepped_loop_of_90_cells_shows_the_interpreters_picture
    assert_checked_and_stepped fill_game_90, 4
  end

  def test_a_stepped_loop_of_100_cells_shows_the_interpreters_picture
    assert_checked_and_stepped fill_game_100, 2
  end

  def test_a_stepped_loop_of_130_cells_shows_the_interpreters_picture
    assert_checked_and_stepped fill_game_130, 4
  end

  def test_a_stepped_loop_of_360_cells_shows_the_interpreters_picture
    assert_checked_and_stepped fill_game_360, 2
  end

  # A fill as wide as the map, the commonest there is: a width that is a power of two is read
  # as a remainder and a quotient, or as a mask and a shift, and is stepped all the same.
  def test_a_fill_as_wide_as_the_map_is_stepped
    assert_checked_and_stepped whole_row_game, 4
  end

  def test_a_fill_by_mask_and_shift_is_stepped
    assert_checked_and_stepped masked_row_game, 4
  end

  # A cell changed before the loop and after it, and the loop over cells already changed: the last
  # change of each stands.
  def test_the_last_change_of_a_cell_stands_over_a_stepped_loop
    assert_checked_and_stepped around_game, 2
  end

  # What takes a loop off the stepped way. Each is a loop whose picture is checked all the same.
  def test_a_scroll_in_the_loop_leaves_the_stepped_way
    assert_checked_and_stepped scroll_game, 0
  end

  def test_a_call_in_the_loop_leaves_the_stepped_way
    assert_checked_and_stepped call_game, 0
  end

  def test_a_cell_shown_now_leaves_the_stepped_way
    assert_checked_and_stepped now_game, 0
  end

  def test_cells_of_a_status_bar_in_the_loop_leave_the_stepped_way
    assert_checked_and_stepped other_background_game, 0
  end

  # A background declared in two scenes is two maps of one name: the cells of the one showing are
  # not the other's, so the loop changes each cell where its place is worked out.
  def test_a_background_declared_in_two_scenes_leaves_the_stepped_way
    assert_checked_and_stepped two_scenes_game, 0
  end

  # A loop that stops itself (`stop_when:`) writes only the cells before it stops, so it is not one
  # run of cells stored straight in.
  def test_a_loop_with_a_stop_condition_leaves_the_stepped_way
    assert_checked_and_stepped stop_when_game(64, 32), 0
  end

  def test_a_loop_with_a_stop_condition_and_a_stepped_width_leaves_the_stepped_way
    assert_checked_and_stepped stop_when_game(60, 20), 0
  end

  # A column that wraps past the map's width puts cells off the map, which are not written.
  def test_a_column_wrapping_past_the_maps_width_leaves_the_stepped_way
    assert_checked_and_stepped wide_wrap_game, 0
  end

  # Rows past the map's last are not written either.
  def test_rows_past_the_maps_height_leave_the_stepped_way
    assert_checked_and_stepped short_map_game, 0
  end

  private def assert_checked_and_stepped(program, loops)
    GBC::CheckedRun.new.run(program, frames: 16)
    rom = VBlank::Console.for(:gbc).builder.cartridge_for(program, title: "STEPPED")
    assert_equal loops, rom.bytes.b.scan(SET_3_H).size, "loops stored straight into the shadow"
  end

  # Every game: a map of tiles, a sprite moving, and each fourth pass a fill of one tile and then
  # the other (the first block of a game is its pictures).
  private def fill_game_90
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      image(:green_art, "#" => :green) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art, "g" => :green_art
      field = background :field, tiles: :set, map: Array.new(32) { "#" * 32 }
      image(:dot, "#" => :white) { "##\n##" }
      dot = sprite :dot, at: [100, 100]
      passes = var :passes, 0
      work = var :work, 0
      func(:busy) { work += 1 }
      game_loop do
        passes += 1
        dot.x += 1
        if (passes & 7) == 4
          90.times do |i|
            field.set_tile i % 20, i / 20, "."
          end
        elsif (passes & 7) == 0
          90.times do |i|
            field.set_tile i % 20, i / 20, "#"
          end
        end
      end
    end
    b.finalize_program
    b.program
  end

  private def fill_game_100
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      image(:green_art, "#" => :green) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art, "g" => :green_art
      field = background :field, tiles: :set, map: Array.new(32) { "#" * 32 }
      image(:dot, "#" => :white) { "##\n##" }
      dot = sprite :dot, at: [100, 100]
      passes = var :passes, 0
      work = var :work, 0
      func(:busy) { work += 1 }
      game_loop do
        passes += 1
        dot.x += 1
        if (passes & 7) == 4
          100.times do |i|
            field.set_tile i % 20, i / 20, "."
          end
        elsif (passes & 7) == 0
          100.times do |i|
            field.set_tile i % 20, i / 20, "#"
          end
        end
      end
    end
    b.finalize_program
    b.program
  end

  private def fill_game_130
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      image(:green_art, "#" => :green) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art, "g" => :green_art
      field = background :field, tiles: :set, map: Array.new(32) { "#" * 32 }
      image(:dot, "#" => :white) { "##\n##" }
      dot = sprite :dot, at: [100, 100]
      passes = var :passes, 0
      work = var :work, 0
      func(:busy) { work += 1 }
      game_loop do
        passes += 1
        dot.x += 1
        if (passes & 7) == 4
          130.times do |i|
            field.set_tile i % 20, i / 20, "."
          end
        elsif (passes & 7) == 0
          130.times do |i|
            field.set_tile i % 20, i / 20, "#"
          end
        end
      end
    end
    b.finalize_program
    b.program
  end

  private def whole_row_game
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      image(:green_art, "#" => :green) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art, "g" => :green_art
      field = background :field, tiles: :set, map: Array.new(32) { "#" * 32 }
      image(:dot, "#" => :white) { "##\n##" }
      dot = sprite :dot, at: [100, 100]
      passes = var :passes, 0
      work = var :work, 0
      func(:busy) { work += 1 }
      game_loop do
        passes += 1
        dot.x += 1
        if (passes & 7) == 4
          200.times do |i|
            field.set_tile i % 32, i / 32, "."
          end
        elsif (passes & 7) == 0
          200.times do |i|
            field.set_tile i % 32, i / 32, "#"
          end
        end
      end
    end
    b.finalize_program
    b.program
  end

  private def masked_row_game
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      image(:green_art, "#" => :green) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art, "g" => :green_art
      field = background :field, tiles: :set, map: Array.new(32) { "#" * 32 }
      image(:dot, "#" => :white) { "##\n##" }
      dot = sprite :dot, at: [100, 100]
      passes = var :passes, 0
      work = var :work, 0
      func(:busy) { work += 1 }
      game_loop do
        passes += 1
        dot.x += 1
        if (passes & 7) == 4
          200.times do |i|
            field.set_tile i & 31, i >> 5, "."
          end
        elsif (passes & 7) == 0
          200.times do |i|
            field.set_tile i & 31, i >> 5, "#"
          end
        end
      end
    end
    b.finalize_program
    b.program
  end

  private def fill_game_360
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      image(:green_art, "#" => :green) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art, "g" => :green_art
      field = background :field, tiles: :set, map: Array.new(32) { "#" * 32 }
      image(:dot, "#" => :white) { "##\n##" }
      dot = sprite :dot, at: [100, 100]
      passes = var :passes, 0
      work = var :work, 0
      func(:busy) { work += 1 }
      game_loop do
        passes += 1
        dot.x += 1
        if (passes & 7) == 4
          360.times do |i|
            field.set_tile i % 20, i / 20, "."
          end
        elsif (passes & 7) == 0
          360.times do |i|
            field.set_tile i % 20, i / 20, "#"
          end
        end
      end
    end
    b.finalize_program
    b.program
  end

  private def two_scenes_game
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      image(:green_art, "#" => :green) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art, "g" => :green_art
      which = var :which, 0
      passes = var :passes, 0
      scene(:one) do
        field = background :field, tiles: :set, map: Array.new(32) { "#" * 32 }
        if passes == 3
          100.times { |i| field.set_tile i % 20, i / 20, "g" }
          which = 1
        end
      end
      scene(:two) do
        field = background :field, tiles: :set, map: Array.new(32) { "." * 32 }
        if passes == 6
          100.times { |i| field.set_tile i % 20, i / 20, "g" }
          which = 0
        end
      end
      game_loop do
        passes += 1
        call({ 0 => :one, 1 => :two }, number: :which)
      end
    end
    b.finalize_program
    b.program
  end

  private def stop_when_game(turns, width)
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:green_art, "#" => :green) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "g" => :green_art
      field = background :field, tiles: :set, map: Array.new(32) { "#" * 32 }
      passes = var :passes, 0
      game_loop do
        passes += 1
        if passes < 4
          repeat(turns, stop_when: passes > 1) do |i|
            field.set_tile i % width, i / width, "g"
          end
        end
      end
    end
    b.finalize_program
    b.program
  end

  private def around_game
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      image(:green_art, "#" => :green) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art, "g" => :green_art
      field = background :field, tiles: :set, map: Array.new(32) { "#" * 32 }
      image(:dot, "#" => :white) { "##\n##" }
      dot = sprite :dot, at: [100, 100]
      passes = var :passes, 0
      work = var :work, 0
      func(:busy) { work += 1 }
      game_loop do
        passes += 1
        dot.x += 1
        if (passes & 7) == 4
          field.set_tile 0, 0, "g"
          100.times do |i|
            field.set_tile i % 20, i / 20, "."
          end
          field.set_tile 1, 0, "g"
        elsif (passes & 7) == 0
          100.times do |i|
            field.set_tile i % 20, i / 20, "#"
          end
        end
      end
    end
    b.finalize_program
    b.program
  end

  private def scroll_game
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      image(:green_art, "#" => :green) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art, "g" => :green_art
      field = background :field, tiles: :set, map: Array.new(32) { "#" * 32 }
      image(:dot, "#" => :white) { "##\n##" }
      dot = sprite :dot, at: [100, 100]
      passes = var :passes, 0
      work = var :work, 0
      func(:busy) { work += 1 }
      game_loop do
        passes += 1
        dot.x += 1
        if (passes & 7) == 4
          100.times do |i|
            field.scroll_by 1, 0
            field.set_tile i % 20, i / 20, "."
          end
        elsif (passes & 7) == 0
          100.times do |i|
            field.scroll_by 1, 0
            field.set_tile i % 20, i / 20, "#"
          end
        end
      end
    end
    b.finalize_program
    b.program
  end

  private def call_game
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      image(:green_art, "#" => :green) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art, "g" => :green_art
      field = background :field, tiles: :set, map: Array.new(32) { "#" * 32 }
      image(:dot, "#" => :white) { "##\n##" }
      dot = sprite :dot, at: [100, 100]
      passes = var :passes, 0
      work = var :work, 0
      func(:busy) { work += 1 }
      game_loop do
        passes += 1
        dot.x += 1
        if (passes & 7) == 4
          100.times do |i|
            call :busy
            field.set_tile i % 20, i / 20, "."
          end
        elsif (passes & 7) == 0
          100.times do |i|
            call :busy
            field.set_tile i % 20, i / 20, "#"
          end
        end
      end
    end
    b.finalize_program
    b.program
  end

  private def now_game
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      image(:green_art, "#" => :green) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art, "g" => :green_art
      field = background :field, tiles: :set, map: Array.new(32) { "#" * 32 }
      image(:dot, "#" => :white) { "##\n##" }
      dot = sprite :dot, at: [100, 100]
      passes = var :passes, 0
      work = var :work, 0
      func(:busy) { work += 1 }
      game_loop do
        passes += 1
        dot.x += 1
        if (passes & 7) == 4
          100.times do |i|
            field.set_tile i % 20, i / 20, ".", now: true
          end
        elsif (passes & 7) == 0
          100.times do |i|
            field.set_tile i % 20, i / 20, "#", now: true
          end
        end
      end
    end
    b.finalize_program
    b.program
  end

  private def other_background_game
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      image(:green_art, "#" => :green) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art, "g" => :green_art
      field = background :field, tiles: :set, map: Array.new(32) { "#" * 32 }
      other = status_bar :bar, tiles: :set, map: Array.new(4) { "#" * 20 }, top: 128
      image(:dot, "#" => :white) { "##\n##" }
      dot = sprite :dot, at: [100, 100]
      passes = var :passes, 0
      work = var :work, 0
      func(:busy) { work += 1 }
      game_loop do
        passes += 1
        dot.x += 1
        if (passes & 7) == 4
          100.times do |i|
            other.set_tile i % 20, (i / 20) % 4, "g"
            field.set_tile i % 20, i / 20, "."
          end
        elsif (passes & 7) == 0
          100.times do |i|
            other.set_tile i % 20, (i / 20) % 4, "g"
            field.set_tile i % 20, i / 20, "#"
          end
        end
      end
    end
    b.finalize_program
    b.program
  end

  private def wide_wrap_game
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      image(:green_art, "#" => :green) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art, "g" => :green_art
      field = background :field, tiles: :set, map: Array.new(32) { "#" * 20 }
      image(:dot, "#" => :white) { "##\n##" }
      dot = sprite :dot, at: [100, 100]
      passes = var :passes, 0
      work = var :work, 0
      func(:busy) { work += 1 }
      game_loop do
        passes += 1
        dot.x += 1
        if (passes & 7) == 4
          100.times do |i|
            field.set_tile i % 25, i / 25, "."
          end
        elsif (passes & 7) == 0
          100.times do |i|
            field.set_tile i % 25, i / 25, "#"
          end
        end
      end
    end
    b.finalize_program
    b.program
  end

  private def short_map_game
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      image(:green_art, "#" => :green) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art, "g" => :green_art
      field = background :field, tiles: :set, map: Array.new(12) { "#" * 32 }
      image(:dot, "#" => :white) { "##\n##" }
      dot = sprite :dot, at: [100, 100]
      passes = var :passes, 0
      work = var :work, 0
      func(:busy) { work += 1 }
      game_loop do
        passes += 1
        dot.x += 1
        if (passes & 7) == 4
          360.times do |i|
            field.set_tile i % 20, i / 20, "."
          end
        elsif (passes & 7) == 0
          360.times do |i|
            field.set_tile i % 20, i / 20, "#"
          end
        end
      end
    end
    b.finalize_program
    b.program
  end
end
