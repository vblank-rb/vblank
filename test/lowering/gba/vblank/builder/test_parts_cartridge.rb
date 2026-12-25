# frozen_string_literal: true

require "test_helper"
require "all/vblank/builder/test_parts"

# `start_over` on the Advance's cartridge: the game of test/all/vblank/builder/test_parts.rb,
# played in the emulator and held to the interpreter (which is game_player on the gba run).
class TestPartsCartridge < Minitest::Test
  include PartGames
  include VBlank::Console::Hardware

  def test_the_console_starts_the_play_over_the_way_the_interpreter_does
    buttons = %i[a b a]
    oracle = played(game_that_starts_again, *buttons)
    keys = { a: KEY_A, b: KEY_B }
    schedule = presses(*buttons).transform_values { |button| keys.fetch(button) }
    rom = assemble_rom(game_that_starts_again, name: "AGAIN")
    v = assert_emulator_loads_rom(rom, frames: (buttons.length * 2) + 6, keys: ->(f) { schedule.fetch(f, 0) },
                                       vars: rom.var_addresses)

    (PLAY_VARIABLES + %i[best games shape first_roll next_roll]).each do |name|
      assert_equal oracle[name], v.var(name), name.to_s
    end
  end

  def test_the_console_puts_back_what_setup_drew
    rom = assemble_rom(game_that_draws_while_setting_up, name: "DRAWN")
    v = assert_emulator_loads_rom(rom, frames: 8, vars: rom.var_addresses)

    assert_equal [13, 13], [v.var(:first), v.var(:back)]
  end

  # The copy of an Array that start_over copies back is memory the profile names.
  def test_the_console_puts_back_an_array_setup_wrote_and_the_profile_names_its_copy
    rom = VBlank.build("ROWS", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :tiled, backdrop: :black
      passes = 0
      back = 0
      part :play
      row = [3, 7]
      repeat(1) { row[1] = 30 }
      game_loop do
        passes += 1
        back = row[1] if passes == 4
        row[1] += 1
        start_over :play if passes == 3
      end
    end
    v = assert_emulator_loads_rom(rom, frames: 8, vars: rom.var_addresses)
    notes = rom.hidden_variables.select { |note| note.why == :start_list }

    assert_equal 30, v.var(:back)
    assert_equal [8], notes.map(&:bytes)
  end
end
