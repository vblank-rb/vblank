# frozen_string_literal: true

require "test_helper"

# A Hash a method makes for one call is set again each time its line runs, so a load has nothing
# to put back in it: `saves_keep_everything` does not ask a record to keep its items.
class TestSavesKeepEverythingPassesAHashOfOneCall < Minitest::Test
  class Pickups
    def tally(kind)
      counts = { left: kind }
      counts[:left] = kind + 1
      return 0 if kind > 50

      counts[:left] += 1
    end
  end

  def test_a_hash_made_and_dropped_in_one_call_is_not_asked_to_be_kept
    game = VBlank.game("HASHSAVE", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      hearts = 3
      found = 0
      pickups = Pickups.new
      save_data(:file) { keep hearts, found }
      saves_keep_everything
      game_loop { found += pickups.tally(found % 9) }
    end

    assert game.program(console: game_console)
  end
end
