# frozen_string_literal: true

require "test_helper"

# `restore_cells` reads the map as declared from a table in the cartridge, which the interpreter
# does not need. The table is declared by the line that first restores, and must still be there
# when the build takes back its walk of that line and walks it again.
class TestDeclarationsKeptCartridge < Minitest::Test
  def test_cells_restored_in_a_loop_walked_again
    game = VBlank.game("RESTORED", consoles: %i[gba]) do
      screen :tiled
      image(:brick, "#" => :green) { "########\n" * 8 }
      tiles :bricks, "#" => :brick
      room = background :room, tiles: :bricks, map: ["##", "##"]
      game_loop do
        3.times do
          room.restore_cells(0, 0, 2, 2)
          break if held(:a)
        end
      end
    end
    verifier = assert_emulator_loads_rom(assemble_rom(game.program(console: :gba)), frames: 10)

    assert verifier.green?(4, 4), "the brick is not on screen"
  end
end
