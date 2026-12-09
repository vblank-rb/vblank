# frozen_string_literal: true

require "test_helper"
require "stringio"

# A write at an index of a list the game also takes from the front of, `ring[n] = n`, measured on the Game Boy Color: the
# slot found from the list's front in one routine that knows the width (Runtime::Lists#emit_narrow_slot), where the general
# write opened the list's header and checked the index in two more calls and took its arguments from quick memory.
class TestGBCRingWriteCost < Minitest::Test
  # A frame's cycles at double speed: 154 lines of 912.
  FRAME_CYCLES = 140_448

  WRITES_A_PASS = 32

  # Measured: a ring of bytes took 1620 cycles a write through rt_list_set and 440 with the slot found in place; a ring of
  # halves 1700 and 520.
  BOUNDS = { byte: 500, half: 600 }.freeze

  BOUNDS.each do |width, bound|
    define_method(:"test_a_write_into_a_ring_of_#{width}s_costs_under_#{bound}_cycles") do
      cost = (awake_share(game(width, writes: true)) - awake_share(game(width, writes: false))) * FRAME_CYCLES / WRITES_A_PASS

      assert_operator cost, :<, bound, "a write costs #{cost.round(1)} cycles"
    end
  end

  # The same game written and read back is the interpreter's on every pass, in each width.
  def test_the_writes_are_the_interpreters_on_every_pass
    BOUNDS.each_key { |width| game_player.run(game(width, writes: true).program(console: :gbc), frames: 6) }
  end

  private

  def game(width, writes:)
    VBlank.game("RING WRITE #{width} #{writes}", consoles: %i[gbc]) do
      ring = list :ring, capacity: 32, width: width
      32.times { |n| ring.push n }
      ring.shift
      ring.push 99
      screen :tiled
      image(:floor, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :floor
      background :field, tiles: :set, map: Array.new(28) { "#" * 32 }
      kept = 0
      game_loop do
        repeat(32) do |n|
          ring[n] = n + kept if writes
          kept += n
        end
        kept &= 7
      end
    end
  end

  def awake_share(game)
    rom = game.build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)
    1 - rom.profile(out: StringIO.new, settle: 10, frames: 30).idle_share
  end
end
