# frozen_string_literal: true

require "test_helper"
require "pack_cells_in_front_tests"

# A background from the data pack held above a row (`above_row:`) is asked about its other settings
# too, so a console that cannot do one of them refuses the game, in words naming the setting
# (Console::Questions#background_settings_question). Asked of the build's own checks, which are
# what a game author gets.
class TestBackgroundQuestions < Minitest::Test
  include PackCellsInFrontGames

  private def refusal_on(console, program)
    built_for = program.copy.tap { |copy| copy.console = console }
    assert_raises(VBlank::IR::Guardrails::ValidationError) do
      VBlank::IR::ProgramChecks.findings_for!(built_for).raise_on_error!
    end.message
  end

  # A background of the made-up Color original held above a row of 8, told +settings+.
  private def held_game(folder, **settings)
    from = color_original(folder, COLOR_SCREEN)
    b = VBlank::Builder.new
    original_screen = COLOR_SCREEN
    b.instance_eval do
      screen :tiled
      pack = data_pack from: from, version: "1" do |slots|
        slots.tiles :video, at: TILES_AT, count: original_screen.video.length
        slots.colors :palette, at: COLORS_AT, count: original_screen.palette.length
        slots.map_cells :map, count: original_screen.cells.length
        slots.fill_from_copy do |copy, filled|
          repeat(original_screen.cells.length) do |at|
            filled[:map].write_cell(at, tile: copy.byte(COLOR_TILE_MAP_AT + at), bank: 0)
          end
        end
      end
      background :held, tiles: pack[:video], map: pack[:map], colors: pack[:palette], across: original_screen.across,
                        above_row: 8, alone: true, **settings
      game_loop { wait_vblank }
    end
    b.finalize_program
    b.program
  end

  def test_cells_in_front_on_a_held_background_are_refused_by_a_console_without_them
    Dir.mktmpdir do |folder|
      message = refusal_on(:dos, held_game(folder, cells_in_front: true))

      assert_includes message, "cells_in_front: true"
      assert_includes message, "DOS"
    end
  end

  def test_a_first_color_solid_on_a_held_background_is_refused_by_a_console_without_it
    Dir.mktmpdir do |folder|
      program = held_game(folder, first_color_solid: true)

      %i[gba].each do |console|
        message = refusal_on(console, program)

        assert_includes message, "first_color_solid: true"
        assert_includes message, VBlank::Console.described(console).title
      end
    end
  end

  # A background with one tile, and +line+ written of it in the loop.
  private def field_game(**settings, &line)
    b = VBlank::Builder.new
    b.instance_eval do
      screen :tiled
      image :dot, width: 8, height: 8, data: Array.new(64, :red)
      tiles :ground, "#" => :dot
      field = background :field, tiles: :ground, map: ["##"], **settings
      game_loop { line&.call(field) }
    end
    b.finalize_program
    b.program
  end

  # A refusal of one setting says what is at fault with that setting, not the console's whole
  # answer for backgrounds, which starts with another one.
  def test_a_refused_setting_is_not_told_the_answer_for_another
    held = field_game(above_row: 8, alone: true)
    hidden = field_game { |field| field.hide }
    boxed = field_game { |field| field.show_only_inside(0, 0, 8, 8) }

    { gba: [held], gbc: [held, hidden, boxed], genesis: [held, hidden, boxed], ps1: [held] }.each do |console, programs|
      programs.zip(["above_row:", "hide", "show_only_inside"]) do |program, setting|
        message = refusal_on(console, program)

        assert_includes message, setting, console
        refute_includes message, "first_color_solid", console
      end
    end
  end
end
