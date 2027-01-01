# frozen_string_literal: true

require "test_helper"
require "stringio"

# A number of an object that setup counts with `times` and then adds to, as the refusal of a
# `repeat` there says to write it, and one a `repeat(1)` adds to, on the Advance's cartridge.
class TestStaleFieldsCartridge < Minitest::Test
  class CountedRow
    attr_reader :x, :y

    def initialize(game)
      @x = 1
      5.times { @x += 8 }
      @x += 2
      @y = 1
      game.func(:bump) { @y += 8 }
      game.repeat(5) { game.call(:bump) }
      game.repeat(1) { @y += 2 }
    end
  end

  # An object frozen before the call of the routine that counts its number.
  class FrozenRow
    attr_reader :x

    def initialize(game)
      @x = 1
      game.func(:bump) { @x += 8 }
      freeze
      game.call(:bump)
    end
  end

  # Ruby raises at the call, so no pass of the loop runs.
  def test_a_game_that_counts_a_frozen_object_builds_and_stops_at_the_call
    rom = VBlank.build("FROZEN", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      passes = 7
      row = FrozenRow.new(self)
      game_loop do
        passes += row.x
        draw_rect_at row.x, 20, 4, 4, :red
      end
    end
    cartridge = VBlank::Diagnostics::Verifier.new(rom, frames: 10, vars: rom.var_addresses)

    assert_equal 7, cartridge.var(:passes)
    refute cartridge.pixel_is?(2, 21, :red)
  end

  def test_a_mended_game_draws_what_ruby_counts
    rom = VBlank.build("COUNT", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      row = CountedRow.new(self)
      x = y = 0
      game_loop do
        x = row.x
        y = row.y
        clear_screen :black
        draw_rect_at row.x, 20, 4, 4, :red
      end
    end
    cartridge = VBlank::Diagnostics::Verifier.new(rom, frames: 10, vars: rom.var_addresses)

    assert_equal [43, 43], [cartridge.var(:x), cartridge.var(:y)]
    assert_equal [false, true, true, false], [42, 43, 46, 47].map { |x| cartridge.pixel_is?(x, 21, :red) }
  end
end
