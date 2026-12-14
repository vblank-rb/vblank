# frozen_string_literal: true

require "test_helper"

# A Hash a method keeps in a field lives past the call, so its items are state: a save that
# leaves them out would put back a game that has lost its gold. `saves_keep_everything` names
# them, with the file and line that made the Hash.
class TestSavesKeepEverythingNamesAHashThatOutlivesItsCall < Minitest::Test
  class Purse
    def initialize
      @h = nil
      @started = 0
    end

    def start
      @h = { gold: 0, keys: 0 }
      @started = 1
    end

    def add = @h[:gold] += 1

    def gold = @h[:gold]
  end

  def test_a_hash_a_call_keeps_in_a_field_is_named_with_its_file_and_line
    error = assert_raises(ArgumentError) do
      VBlank.game("PURSE", consoles: [game_console], plain_ruby: :compiled) do
        screen :bitmap
        total = passes = 0
        purse = Purse.new
        save_data(:file) { keep total, passes }
        saves_keep_everything except: %i[purse_h purse_started]
        game_loop do
          passes += 1
          purse.start if passes == 1
          purse.add
          total = purse.gold
        end
      end.program(console: game_console)
    end

    assert_includes error.message, "saves_keep_everything"
    assert_includes error.message, "#{File.basename(__FILE__)}:#{__LINE__ - 27}"
  end
end
