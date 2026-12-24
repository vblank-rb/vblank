# frozen_string_literal: true

require "test_helper"
require "stringio"
require "all/vblank/dsl/test_list_fill_word"

# A list filled in one step on the Advance's cartridge: the items read back in the emulator, and
# what clearing a box costs a frame. The same fills on every run are in
# test/all/vblank/dsl/test_list_fill_word.rb.
class TestListFillWordCartridge < Minitest::Test
  include ListFillWordGames

  # A byte list of SIZE items, all 0, filled each pass as +fill+ says (:whole or :run), with a few
  # items read into variables so the cartridge can be read back. Each fill is written out in its
  # own loop, since a block run with instance_exec cannot run on the console.
  private def filling_game(fill)
    VBlank.game("LISTFILL", consoles: %i[gba]) do
      screen :tiled
      # A full build refuses a tiled screen with nothing on it.
      image(:dot, "#" => :white) { "########\n" * 8 }
      sprite :dot, at: [0, 0]
      canvas = list :canvas, capacity: SIZE, width: :byte, fast: false
      repeat(SIZE) { canvas.push 0 }
      shade = 0x77
      start = 5
      first = 0
      before = 0
      inside = 0
      after = 0
      last = 0
      held = 0
      if fill == :run
        game_loop do
          start += 1 if pressed(:a) # a write, so that start is a number the game keeps
          canvas.fill 0xFF, from: start, count: start - 2
          first = canvas[0]
          before = canvas[4]
          inside = canvas[6]
          after = canvas[8]
          last = canvas[SIZE - 1]
          held = canvas.length
        end
      else
        game_loop do
          shade += 1 if pressed(:a) # a write, so that shade is a number the game keeps
          canvas.fill shade
          first = canvas[0]
          before = canvas[4]
          inside = canvas[6]
          after = canvas[8]
          last = canvas[SIZE - 1]
          held = canvas.length
        end
      end
    end.checked_program(err: nil, console: :gba)
  end

  private def on_console(fill)
    rom = assemble_rom(filling_game(fill), name: "LISTFILL")
    v = assert_emulator_loads_rom(rom, frames: 4, vars: rom.var_addresses)
    READINGS.map { |name| v.var(name) }
  end

  def test_the_whole_list_takes_a_value_worked_out_as_the_game_runs
    assert_equal [0x77, 0x77, 0x77, 0x77, 0x77, SIZE], on_console(:whole)
  end

  # A byte that reads below nothing goes in as the console's byte does: 0xFF is -1.
  def test_a_run_from_a_worked_out_start_sets_only_those_items
    assert_equal [0, 0, -1, 0, 0, SIZE], on_console(:run)
  end

  # What it is for: a dialogue box's 3,328 bytes cleared on the frame it opens. One at a time
  # from the cartridge, that is most of a frame; filled, a small part of one.
  def test_clearing_a_box_every_frame_takes_a_small_part_of_it
    rom = assemble_rom(filling_game(:whole), name: "CLEARBOX")
    result = VBlank::Diagnostics::Profiler.run(rom, frames: 30, picture: false)

    assert_operator result.idle_share, :>, 0.95, "the clear left #{result.idle_share} of the frame"
  end
end
