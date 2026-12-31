# frozen_string_literal: true

require "test_helper"
require "stringio"
require "white_room_light_games"

# A light whose shape reads a number a timer's handler changes. A tick can fall between the end of
# a pass, where the light's rows are worked out, and the wake, so the gap has to look at the number
# again. The edge is held to the number the pass read, since when a timer starts its ticks differs
# from backend to backend.
class TestLightTimerNumberCartridge < Minitest::Test
  include WhiteRoomLightGames

  def setup
    require_emulator!
  end

  def test_the_light_is_the_number_a_handler_has_just_changed
    assert_edge_is_the_number_read { |ticks| timer(:c, per_second: 60).on_tick { ticks.call } }
  end

  # The same number changed by a routine the handler calls.
  def test_the_light_is_the_number_a_routine_the_handler_calls_has_changed
    assert_edge_is_the_number_read do |ticks|
      func(:count) { ticks.call }
      timer(:c, per_second: 60).on_tick { call :count }
    end
  end

  # +counting+ is handed a lambda that adds one to the number, and declares what changes it.
  private def assert_edge_is_the_number_read(&counting)
    game = lit_room_block do |light|
      n = 0
      seen = 0
      instance_exec(-> { n += 1 }, &counting)
      light.shape { |_row| [80, 100 + (n & 63)] }
      game_loop { seen = n }
    end
    rom = VBlank.build("TICKLIT", console: :gba, out: StringIO.new, err: StringIO.new, &game)
    run = VBlank::Diagnostics::Verifier.new(rom, frames: 8)
    numbers = Array.new(12) do
      run.step(1)
      seen = run.var(:seen)
      edge = (0...240).select { |x| run.pixel(x, 80)[:r] > 200 }.max + 1
      assert_equal 100 + seen, edge
      seen
    end

    assert_operator numbers.uniq.size, :>, 8, "the number goes up as the frames go by"
  end
end
