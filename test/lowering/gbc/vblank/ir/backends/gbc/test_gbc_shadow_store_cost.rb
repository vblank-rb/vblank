# frozen_string_literal: true

require "test_helper"
require "stringio"

# What storing each cell into the shadow costs a pass (GBC::Runtime::Picture#emit_shadow_store). The
# same loop is played twice: once as a game that keeps the shadow, and once beside a map bigger
# than the grid in a scene never reached, which leaves a game on the far list of cells
# (Lowering::Picture#shadow_map?) and changes nothing about the cell's own path. The difference is
# the store.
#
# It is counted from the instructions (Pan Docs, "CPU Instruction Set", machine cycles, which are
# the instruction cycles the profiler counts at the double speed the game runs at): push 4, load
# A 2, write to SVBK 3, load DE 3, add HL 2, store 2, load DE 3, add HL 2, store 2, load A 2, write
# to SVBK 3, pop 3 = 31.
class TestGBCShadowStoreCost < Minitest::Test
  GBC = VBlank::IR::Backends::GBC

  CELLS = 100
  STORE_CYCLES = 31
  # The profiler counts in quarter cycles and the pass ends on one of them, so a hundred cells read
  # a fraction of a cycle off. A store a whole cycle longer or shorter still fails.
  MARGIN_CYCLES = 0.5

  NOTHING_PRESSED = VBlank::Playthroughs::Tape.parse(<<~TAPE)
    vblank tape 1
    recorded on: SHADOW 0x00000000
    starts from: power-on
  TAPE

  def test_a_cell_stored_in_the_shadow_costs_the_store_and_nothing_else
    with = cycles_a_pass(cells_game(shadow: true))
    without = cycles_a_pass(cells_game(shadow: false))
    each_cell = (with - without) / CELLS.to_f

    assert_in_delta STORE_CYCLES, each_cell, MARGIN_CYCLES,
                    "a cell cost #{each_cell.round(2)} cycles more in the shadow"
  end

  # A map put up is copied into the shadow by the processor, a row at a time. Each of a row's first
  # 31 bytes is load A from [HL+] 2, store 2 and inc E 1, 5 cycles; the last is 2 and 2 and inc DE
  # 2; then dec B 1 and a jump back 3: 165 cycles a row (Pan Docs, "CPU Instruction Set"). A row
  # of the map is two of them, its tiles and its colours. Two put-ups of different heights differ
  # in the shadow's cost by the rows between them, whatever the fixed cost of a put-up is.
  #
  # The tall put-up is 16 rows and not more: measured every 4 rows from 4 to 24, each step of 4
  # costs exactly 4 rows (1320 cycles) up to 16. The readings past 16 are short by a fraction of
  # a put-up that falls in the measuring window, not a change in the copy, whose instructions
  # are the same. The tall put-up stays where the steps are exact.
  ROW_CYCLES = 2 * 165
  TALL_ROWS = 16
  SHORT_ROWS = 8

  def test_a_map_put_up_costs_a_copy_of_each_of_its_rows_into_the_shadow
    tall = shadow_cost_of_put_up(TALL_ROWS)
    short = shadow_cost_of_put_up(SHORT_ROWS)
    each_row = (tall - short) / (TALL_ROWS - SHORT_ROWS).to_f

    assert_in_delta ROW_CYCLES, each_row, MARGIN_CYCLES, "a row put up cost #{each_row.round(1)} cycles more in the shadow"
  end

  private def shadow_cost_of_put_up(rows)
    cycles_a_pass(put_up_game(rows, shadow: true)) - cycles_a_pass(put_up_game(rows, shadow: false))
  end

  # Two scenes, each a map of +rows+ rows with a cell changed from a loop, taken in turn a pass
  # each, so every pass puts one up.
  private def put_up_game(rows, shadow:)
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art
      scene(:one) do
        first = background :first, tiles: :set, map: Array.new(rows) { "#" * 32 }
        repeat(2) { first.set_tile 0, 0, "." }
      end
      scene(:two) { background :second, tiles: :set, map: Array.new(rows) { "." * 32 } }
      across = shadow ? 32 : 64
      scene(:never) { background :wide, tiles: :set, map: Array.new(across) { "#" * across } }
      which = var :which, 0
      game_loop do
        which = 1 - which
        call({ 0 => :one, 1 => :two }, number: :which)
      end
    end
    b.finalize_program
    b.program
  end

  # The units the game is awake for each pass ended, over sixty frames, as instruction cycles.
  private def cycles_a_pass(program)
    rom = VBlank::Console.for(:gbc).builder.cartridge_for(program, title: "SHADOW")
    result = rom.profile(out: StringIO.new, tape: NOTHING_PRESSED, frames: 10..69)
    frame_units = 154 * 228 * 4
    units = result.readings.sum { |reading| reading.awake_share * frame_units }
    units / result.readings.sum { |reading| reading.passes_ended.to_i } / 4
  end

  # CELLS cells a pass, each the other tile from the pass before, from a counted loop.
  private def cells_game(shadow:)
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art
      field = background :field, tiles: :set, map: Array.new(32) { "#" * 32 }
      across = shadow ? 32 : 64
      scene(:never) { background :wide, tiles: :set, map: Array.new(across) { "#" * across } }
      passes = var :passes, 0
      at = var :at, 0
      game_loop do
        passes += 1
        at = 0
        repeat(CELLS) do
          if (passes & 1) == 0
            field.set_tile at, 0, "."
          else
            field.set_tile at, 0, "#"
          end
          at = (at + 1) & 15
        end
      end
    end
    b.finalize_program
    b.program
  end
end
