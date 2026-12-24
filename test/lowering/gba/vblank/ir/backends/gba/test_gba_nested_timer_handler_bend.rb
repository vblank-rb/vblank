# frozen_string_literal: true

require "test_helper"

# A timer's handler that lets the screen's interrupts in while it runs
# (GBA#emit_nested_timer_handler) and a background bent a line at a time in a game that never waits
# for a frame, whose block runs from the line interrupt (GBA::Raster#emit_row_bend_handler). Both
# call one routine, which keeps its
# loop's count in memory: the line interrupt comes in while the handler is part way through that
# routine, so what it leaves in the count must not reach the handler's own call.
class TestGBANestedTimerHandlerBend < Minitest::Test
  Score = VBlank::Audio::Score

  TURNS = 8
  CALLS = 40

  private def tune
    Score.new(tempo: 75, ticks_per_beat: 48, length: 4, plays_once: true,
              parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :A5, length: 2)])])
  end

  # The handler runs :tally CALLS times, each TURNS turns of a loop that calls two routines (so the
  # count is kept in memory). A turn counts for the handler only while +who+ is 1, and the bend's
  # block sets +who+ to 2 for its own tally. +bad+ counts handler runs whose turns were not all
  # counted once.
  private def program(shares_routine:)
    hit = tune
    b = Builder.new(options: VBlank::Cartridge::Options.new(frame_sync: :manual))
    b.instance_eval do
      screen :tiled
      image(:bar, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
      tiles :stripes, "#" => :bar
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      sound_driver interrupts_per_second: 300
      sfx = sound_effects :sfx, { hit: hit }
      who = 0
      counted = 0
      other = 0
      bad = 0
      runs = 0
      passes = 0
      kept = 0
      func(:own_turn) { counted += 1 if who == 1 }
      func(:any_turn) { other += 1 }
      func(:tally) do
        repeat(TURNS) do
          call :own_turn
          call :any_turn
        end
      end
      func(:other_tally) do
        repeat(TURNS) do
          call :any_turn
          call :any_turn
        end
      end
      timer(:beat, per_second: 300).on_tick do
        who = 1
        counted = 0
        repeat(CALLS) { call :tally }
        bad += 1 if counted != TURNS * CALLS
        runs += 1
        who = 0
      end
      water.scroll_each_row do |row|
        kept = who
        who = 2
        call(shares_routine ? :tally : :other_tally)
        who = kept
        row % 8
      end
      game_loop do
        kept += 1 if pressed(:a) # a write, so that kept is a number the game keeps
        sfx.play :hit if passes == 3
        passes += 1
      end
    end
    b.finalize_program
    b.program
  end

  private def played(program, name)
    rom = assemble_rom(program, name: name)
    assert_emulator_loads_rom(rom, frames: 60, vars: rom.var_addresses)
  end

  def test_a_bend_calling_a_routine_the_handler_is_part_way_through_leaves_the_handlers_count
    v = played(program(shares_routine: true), "NESTBEND")

    assert_operator v.var(:runs), :>, 10, "the handler kept running"
    assert_equal 0, v.var(:bad), "every turn of the handler's loops was counted once"
  end

  def test_a_bend_calling_a_routine_of_its_own_leaves_the_handlers_count
    v = played(program(shares_routine: false), "NESTBEND2")

    assert_operator v.var(:runs), :>, 10, "the handler kept running"
    assert_equal 0, v.var(:bad), "every turn of the handler's loops was counted once"
  end
end
