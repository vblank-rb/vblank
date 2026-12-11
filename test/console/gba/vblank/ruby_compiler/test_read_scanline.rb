# frozen_string_literal: true

require "test_helper"

# `read_scanline` is a verb of Builder::Debug, which a probe game `extend`s into its builder. The
# compiler walks it where the game's loop calls it, as it walks any verb.
class TestReadScanline < Minitest::Test
  def test_a_game_that_reads_the_scanline_in_its_loop_builds_the_reading
    program = VBlank.game("SCANLINE", consoles: %i[gba], plain_ruby: :compiled) do
      extend(VBlank::Builder::Debug)
      waited = 0
      game_loop do
        waited += 1 while ((read_scanline + 68) % 228) < 100
      end
    end.program(console: :gba)

    assert_includes program.walk.map(&:kind), :read_scanline
  end
end
