# frozen_string_literal: true

require "test_helper"

# Keeps the item of an Array its caller names, which past the end is nil.
class FullMemoryShelf
  def initialize
    @items = Array.new(3) { |i| i }
    @first = @second = @third = @fourth = 0
  end

  def keep(place)
    @fourth = @third
    @third = @second
    @second = @first
    @first = @items[place]
  end
end

# A place that may hold nil keeps a byte beside it that says whether it does. A game that fits a
# Game Boy Color's work memory only without those is built with each read past the end stopping the
# game.
class TestNilsInAFullMemory < Minitest::Test
  # The game with +kept+ numbers beside its shelf, or nil where it does not fit.
  def cartridge(kept)
    VBlank.build("FULL", console: :gbc, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      shelf = FullMemoryShelf.new
      filler = Array.new(4080, 0)
      more = Array.new(kept, 0)
      turn = 0
      game_loop do
        turn += 1
        filler[turn % 4080] = 1
        more[turn % kept] = 1
        shelf.keep(turn & 3)
      end
    end
  rescue VBlank::BuildError
    nil
  end

  def stops(rom) = rom.source_program.walk.count { |node| node.kind == :stop }

  def test_a_game_that_fits_only_without_its_nils_is_built_so
    most = (1000..4000).bsearch { |kept| cartridge(kept).nil? } - 1

    assert_equal 0, stops(cartridge(most - 100)), "a game with room to spare goes on with nil"
    assert_equal 1, stops(cartridge(most)), "a game with no room to spare stops at the read"
  end
end
